import CryptoKit
import Foundation

struct PushSubscription: Codable, Equatable, Sendable {
  let endpoint: String
  let keys: Keys
  let vapid: VapidPair?

  init(endpoint: String, keys: Keys, vapid: VapidPair? = nil) {
    self.endpoint = endpoint
    self.keys = keys
    self.vapid = vapid
  }

  enum CodingKeys: String, CodingKey { case endpoint, keys, vapid }
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    endpoint = try container.decode(String.self, forKey: .endpoint)
    keys = try container.decode(Keys.self, forKey: .keys)
    vapid = try container.decodeIfPresent(VapidPair.self, forKey: .vapid)
  }

  struct Keys: Codable, Equatable, Sendable {
    let p256dh: String
    let auth: String
  }
}
struct VapidPair: Codable, Equatable, Sendable { let pub: String; let priv: String }

struct PushRequest: Codable, Sendable {
  let title: String
  let body: String
}

private struct PushFile: Codable {
  var subscriptions: [PushSubscription] = []
  var badge = 0
  var alertsRejected = false
}

enum PushError: Error { case invalidSubscription, invalidBody, rateLimited }

final class PushManager: @unchecked Sendable {
  private let lock = NSLock()
  private var file: PushFile
  private var lastNotify: Date?
  private let logger: (String) -> Void
  private let macID: String
  private let macName: String
  let vapidKey: String
  var alertsRejected: Bool { lock.lock(); defer { lock.unlock() }; return file.alertsRejected }

  init(macID: String = "unknown", macName: String = "Mac", logger: @escaping (String) -> Void = { _ in }) throws {
    self.logger = logger
    self.macID = macID
    self.macName = macName
    let home = Token.home
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let keyURL = home.appendingPathComponent("vapid.key")
    let privateKey: P256.Signing.PrivateKey
    if let data = try? Data(contentsOf: keyURL), data.count == 32 {
      privateKey = try P256.Signing.PrivateKey(rawRepresentation: data)
    } else {
      privateKey = P256.Signing.PrivateKey()
      try privateKey.rawRepresentation.write(to: keyURL, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    }
    self.vapidKey = privateKey.publicKey.x963Representation.base64URLEncoded()
    self.privateKey = privateKey
    let storeURL = home.appendingPathComponent("push.json")
    if let data = try? Data(contentsOf: storeURL),
      let saved = try? JSONDecoder().decode(PushFile.self, from: data)
    {
      file = saved
    } else {
      file = PushFile()
    }
    self.storeURL = storeURL
  }

  private let privateKey: P256.Signing.PrivateKey
  private let storeURL: URL

  func resetBadge() {
    lock.lock()
    file.badge = 0
    saveLocked()
    lock.unlock()
  }

  /// Newest first. Same endpoint or same phone key (= same phone) replaces the older entry: Apple keeps answering
  /// 201 for a dead endpoint, so a stale one would never be pruned. Keeps at most 5.
  static func adding(_ subscription: PushSubscription, to list: [PushSubscription]) -> [PushSubscription] {
    let others = list.filter {
      $0.endpoint != subscription.endpoint
        && ($0.vapid == nil || $0.vapid?.pub != subscription.vapid?.pub)
    }
    return Array(([subscription] + others).prefix(5))
  }

  func add(_ subscription: PushSubscription) throws {
    guard Self.valid(subscription) else { throw PushError.invalidSubscription }
    lock.lock()
    defer { lock.unlock() }
    file.subscriptions = Self.adding(subscription, to: file.subscriptions)
    file.alertsRejected = false
    saveLocked()
  }

  func notify(title: String, body: String) throws -> Int {
    guard title.count <= 80, body.count <= 300, !title.isEmpty, !body.isEmpty else {
      throw PushError.invalidBody
    }
    lock.lock()
    if let lastNotify, Date().timeIntervalSince(lastNotify) < 5 {
      lock.unlock()
      throw PushError.rateLimited
    }
    lastNotify = Date()
    file.badge += 1
    let badge = file.badge
    let subscriptions = file.subscriptions
    saveLocked()
    lock.unlock()
    guard !subscriptions.isEmpty else { return 0 }
    let payload = try JSONSerialization.data(withJSONObject: ["title": title, "body": body, "mac": ["id": macID, "name": macName], "ts": Int(Date().timeIntervalSince1970 * 1000)])
    let key = privateKey
    Task.detached { [weak self] in
      for subscription in subscriptions {
        do {
          let request = try Self.request(for: subscription, payload: payload, key: subscription.vapid.flatMap(Self.privateKey) ?? key)
          if ProcessInfo.processInfo.environment["MACKL_PUSH_DRY"] == "1" {
            let key = request.value(forHTTPHeaderField: "Authorization")?.split(separator: "k=").last.map(String.init) ?? ""
            let object: [String: Any] = ["endpoint": subscription.endpoint, "k": key, "payload": try JSONSerialization.jsonObject(with: payload)]
            let line = try JSONSerialization.data(withJSONObject: object) + Data([10])
            if let handle = try? FileHandle(forWritingTo: Token.home.appendingPathComponent("push.log")) {
              handle.seekToEndOfFile(); try? handle.write(contentsOf: line); try? handle.close()
            } else { try? line.write(to: Token.home.appendingPathComponent("push.log"), options: .atomic) }
            continue
          }
          let (data, response) = try await URLSession.shared.data(for: request)
          guard let http = response as? HTTPURLResponse else { continue }
          // Every response is logged: "no error line" must never stand in for "delivered".
          self?.logger(
            "push \(http.statusCode) \(URL(string: subscription.endpoint)?.host ?? "?"): "
              + String(decoding: data, as: UTF8.self))
          if http.statusCode == 404 || http.statusCode == 410 {
            self?.remove(endpoint: subscription.endpoint)
          }
        } catch { self?.logger("push failed: \(error)") }
      }
    }
    return subscriptions.count
  }

  private func remove(endpoint: String) {
    lock.lock()
    file.subscriptions.removeAll { $0.endpoint == endpoint }
    file.alertsRejected = true
    saveLocked()
    lock.unlock()
  }

  private func saveLocked() {
    guard let data = try? JSONEncoder().encode(file) else { return }
    try? data.write(to: storeURL, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
  }

  static func valid(_ sub: PushSubscription) -> Bool {
    guard let url = URL(string: sub.endpoint), url.scheme == "https", let host = url.host else {
      return false
    }
    let allowed =
      host.hasSuffix(".push.apple.com") || host == "fcm.googleapis.com"
      || host == "updates.push.services.mozilla.com"
    guard allowed, let p256dh = Data(base64URL: sub.keys.p256dh),
      let auth = Data(base64URL: sub.keys.auth)
    else { return false }
    guard p256dh.count == 65 && p256dh.first == 4 && auth.count == 16 else { return false }
    if let vapid = sub.vapid { return validVapid(vapid) }
    return true
  }

  private static func validVapid(_ pair: VapidPair) -> Bool {
    guard let pub = Data(base64URL: pair.pub), pub.count == 65, pub.first == 4,
      let raw = Data(base64URL: pair.priv), raw.count == 32,
      let privateKey = try? P256.Signing.PrivateKey(rawRepresentation: raw)
    else { return false }
    return privateKey.publicKey.x963Representation == pub
  }

  private static func privateKey(_ pair: VapidPair) -> P256.Signing.PrivateKey? {
    guard let raw = Data(base64URL: pair.priv), let key = try? P256.Signing.PrivateKey(rawRepresentation: raw) else { return nil }
    return key
  }

  static func request(
    for sub: PushSubscription, payload: Data, key: P256.Signing.PrivateKey
  ) throws -> URLRequest {
    guard let endpoint = URL(string: sub.endpoint),
      let clientKeyData = Data(base64URL: sub.keys.p256dh),
      let auth = Data(base64URL: sub.keys.auth),
      let clientKey = try? P256.KeyAgreement.PublicKey(x963Representation: clientKeyData)
    else { throw PushError.invalidSubscription }
    let ephemeral = P256.KeyAgreement.PrivateKey()
    let record = try encrypt(
      payload: payload, clientKey: clientKey, clientKeyData: clientKeyData, auth: auth,
      salt: Data((0..<16).map { _ in UInt8.random(in: 0...255) }), ephemeral: ephemeral)
    let jwt = try vapidJWT(key: key, endpoint: endpoint)
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.httpBody = record
    request.setValue("aes128gcm", forHTTPHeaderField: "Content-Encoding")
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    request.setValue("3600", forHTTPHeaderField: "TTL")
    request.setValue("high", forHTTPHeaderField: "Urgency")
    request.setValue(
      "vapid t=\(jwt), k=\(key.publicKey.x963Representation.base64URLEncoded())",
      forHTTPHeaderField: "Authorization")
    return request
  }

  static func encrypt(
    payload: Data, clientKey: P256.KeyAgreement.PublicKey, clientKeyData: Data, auth: Data,
    salt: Data, ephemeral: P256.KeyAgreement.PrivateKey
  ) throws -> Data {
    let shared = try ephemeral.sharedSecretFromKeyAgreement(with: clientKey)
    let sharedData = shared.withUnsafeBytes { Data($0) }
    let prkKey = HKDF<SHA256>.extract(
      inputKeyMaterial: SymmetricKey(data: sharedData), salt: auth)
    let info = Data("WebPush: info\0".utf8) + clientKeyData + ephemeral.publicKey.x963Representation
    let ikm = HKDF<SHA256>.expand(pseudoRandomKey: prkKey, info: info, outputByteCount: 32)
    precondition(salt.count == 16)
    let ikmData = ikm.withUnsafeBytes { Data($0) }
    let prk = HKDF<SHA256>.extract(inputKeyMaterial: SymmetricKey(data: ikmData), salt: salt)
    let cek = HKDF<SHA256>.expand(
      pseudoRandomKey: prk, info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
    let nonce = HKDF<SHA256>.expand(
      pseudoRandomKey: prk, info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
    let nonceData = nonce.withUnsafeBytes { Data($0) }
    let sealed = try AES.GCM.seal(
      payload + Data([2]), using: cek, nonce: try AES.GCM.Nonce(data: nonceData))
    var record = salt
    var size = UInt32(4096).bigEndian
    withUnsafeBytes(of: &size) { record.append(contentsOf: $0) }
    record.append(65)
    record.append(ephemeral.publicKey.x963Representation)
    record.append(sealed.ciphertext)
    record.append(sealed.tag)
    return record
  }

  static func vapidJWT(key: P256.Signing.PrivateKey, endpoint: URL) throws -> String {
    guard let host = endpoint.host else { throw PushError.invalidSubscription }
    let origin = "\(endpoint.scheme ?? "https")://\(host)\(endpoint.port.map { ":\($0)" } ?? "")"
    let header = Data(#"{"typ":"JWT","alg":"ES256"}"#.utf8).base64URLEncoded()
    let exp = Int(Date().timeIntervalSince1970) + 43_200
    let claims = Data(
      "{\"aud\":\"\(origin)\",\"exp\":\(exp),\"sub\":\"mailto:mackl@example.com\"}".utf8
    ).base64URLEncoded()
    let message = Data("\(header).\(claims)".utf8)
    let signature = try key.signature(for: message).rawRepresentation
    return "\(header).\(claims).\(signature.base64URLEncoded())"
  }
}

extension Data {
  fileprivate init?(base64URL value: String) {
    var value = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    value += String(repeating: "=", count: (4 - value.count % 4) % 4)
    self.init(base64Encoded: value)
  }
  fileprivate func base64URLEncoded() -> String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
}

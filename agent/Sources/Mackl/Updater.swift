import CryptoKit
import Foundation
import Logging
import Security

struct UpdateManifest: Codable, Equatable, Sendable {
  let version: String
  let zip: String
  let sha256: String
  let size: Int64
  let minimumSystemVersion: String

  func validate(runningVersion: String, systemVersion: String) throws {
    guard UpdateVersion(version) != nil, UpdateVersion(runningVersion) != nil else {
      throw UpdateError.invalidManifest("invalid version")
    }
    guard UpdateVersion(minimumSystemVersion, allowTwoComponents: true) != nil,
      UpdateVersion(systemVersion, allowTwoComponents: true) != nil
    else {
      throw UpdateError.invalidManifest("invalid minimum system version")
    }
    guard zip == "Mackl-\(version).zip" else {
      throw UpdateError.invalidManifest("zip name does not match version")
    }
    guard (1...(300 * 1024 * 1024)).contains(size) else {
      throw UpdateError.invalidManifest("zip size is out of range")
    }
    guard sha256.utf8.count == 64,
      sha256.utf8.allSatisfy({
        ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102)
      })
    else { throw UpdateError.invalidManifest("sha256 is not hexadecimal") }
    guard let minimum = UpdateVersion(minimumSystemVersion, allowTwoComponents: true),
      let system = UpdateVersion(systemVersion, allowTwoComponents: true), minimum <= system
    else { throw UpdateError.invalidManifest("macOS \(minimumSystemVersion) is required") }
  }
}

struct UpdateVersion: Comparable, Sendable {
  let parts: [Int]
  init?(_ value: String) {
    self.init(value, allowTwoComponents: false)
  }
  init?(_ value: String, allowTwoComponents: Bool) {
    let pieces = value.split(separator: ".", omittingEmptySubsequences: false)
    guard pieces.count == 3 || (allowTwoComponents && pieces.count == 2),
      pieces.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 9 })
    else {
      return nil
    }
    var parsed = [Int]()
    for piece in pieces {
      guard piece.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let number = Int(piece) else {
        return nil
      }
      parsed.append(number)
    }
    while parsed.count < 3 { parsed.append(0) }
    parts = parsed
  }
  static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
  static func valid(_ value: String) -> Bool { UpdateVersion(value) != nil }
  static func compare(_ left: String, _ right: String) -> ComparisonResult {
    guard let lhs = UpdateVersion(left), let rhs = UpdateVersion(right) else { return .orderedSame }
    if lhs < rhs { return .orderedAscending }
    if rhs < lhs { return .orderedDescending }
    return .orderedSame
  }
}

enum UpdateError: LocalizedError, Equatable {
  case unavailable
  case network(String)
  case invalidManifest(String)
  case invalidSignature
  case invalidArchive(String)
  case invalidApp(String)
  case notWritable
  case install(String)
  var errorDescription: String? {
    switch self {
    case .unavailable: return "Updates are unavailable"
    case .network(let value), .invalidManifest(let value), .invalidArchive(let value),
      .invalidApp(let value), .install(let value):
      return value
    case .invalidSignature: return "The update signature is invalid"
    case .notWritable: return "Download the new version from GitHub"
    }
  }
}

enum UpdateSchedule {
  static func shouldCheck(now: Date, lastSuccessfulCheck: Date?, enabled: Bool) -> Bool {
    guard enabled else { return false }
    guard let lastSuccessfulCheck else { return true }
    return now.timeIntervalSince(lastSuccessfulCheck) > 24 * 60 * 60
  }
}

struct UpdateConfig: Sendable {
  let home: URL?
  let baseURL: URL?
  let key: Data?
  let app: URL?
  let version: String?
  let idleTimeout: TimeInterval
  init(environment: [String: String]) {
    guard let rawHome = environment["MACKL_HOME"], !rawHome.isEmpty else {
      home = nil
      baseURL = nil
      key = nil
      app = nil
      version = nil
      idleTimeout = 30
      return
    }
    home = URL(fileURLWithPath: rawHome)
    baseURL = environment["MACKL_UPDATE_BASE_URL"].flatMap { URL(string: $0) }
    key = environment["MACKL_UPDATE_KEY"].flatMap { Data(base64Encoded: $0) }
    app = environment["MACKL_UPDATE_APP"].map(URL.init(fileURLWithPath:))
    version = environment["MACKL_UPDATE_VERSION"]
    idleTimeout = environment["MACKL_UPDATE_TIMEOUT"].flatMap(TimeInterval.init) ?? 30
  }
}

private final class UpdateLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let maxBytes: Int64
  private let destination: URL?
  private let progress: ((Int64) -> Void)?
  private let done = DispatchSemaphore(value: 0)
  private let lock = NSLock()
  private var output = Data()
  private var file: FileHandle?
  private var response: HTTPURLResponse?
  private var failure: Error?
  private var tooLarge = false
  private var bytes = Int64(0)

  init(maxBytes: Int64, destination: URL? = nil, progress: ((Int64) -> Void)? = nil) throws {
    self.maxBytes = maxBytes
    self.destination = destination
    self.progress = progress
    if let destination {
      FileManager.default.createFile(atPath: destination.path, contents: nil)
      file = try FileHandle(forWritingTo: destination)
    }
  }

  func load(_ url: URL, idleTimeout: TimeInterval) throws -> Data {
    var request = URLRequest(url: url)
    request.timeoutInterval = idleTimeout
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    session.dataTask(with: request).resume()
    done.wait()
    session.invalidateAndCancel()
    try file?.close()
    if tooLarge { throw UpdateError.network("update response is too large") }
    if let failure { throw UpdateError.network(failure.localizedDescription) }
    guard response?.statusCode == 200 else {
      throw UpdateError.network("update server returned an unexpected status")
    }
    return output
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    self.response = response as? HTTPURLResponse
    completionHandler(.allow)
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard request.url?.scheme == "https" else {
      failure = UpdateError.network("redirects must use HTTPS")
      completionHandler(nil)
      return
    }
    completionHandler(request)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    lock.lock()
    defer { lock.unlock() }
    let count = bytes + Int64(data.count)
    if count > maxBytes {
      tooLarge = true
      dataTask.cancel()
      return
    }
    do { try file?.write(contentsOf: data) } catch {
      failure = error
      dataTask.cancel()
      return
    }
    if destination == nil { output.append(data) }
    bytes = count
    progress?(count)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if let error, !tooLarge { failure = error }
    done.signal()
  }
}

enum Updater {
  static let githubBase =
    URL(string: "https://github.com/LalwaniPalash/mackl/releases/latest/download/")
    ?? URL(fileURLWithPath: "/")
  static let releasesPage =
    URL(string: "https://github.com/LalwaniPalash/mackl/releases") ?? URL(fileURLWithPath: "/")
  static let releaseBase = "https://github.com/LalwaniPalash/mackl/releases/download/"
  private static let operationLock = NSLock()
  static var isRelease: Bool {
    (Bundle.main.object(forInfoDictionaryKey: "MacklRelease") as? Bool) == true
  }
  static var isAdHoc: Bool {
    var code: SecStaticCode?
    guard
      SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, SecCSFlags(), &code)
        == errSecSuccess, let code
    else { return false }
    var info: CFDictionary?
    guard
      SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        == errSecSuccess,
      let values = info as? [String: Any],
      let flags = values[kSecCodeInfoFlags as String] as? NSNumber
    else { return false }
    return flags.intValue & 0x0002 != 0
  }
  static var currentVersion: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
  }
  static var publicKey: Data? {
    guard let value = Bundle.main.object(forInfoDictionaryKey: "MacklUpdatePublicKey") as? String,
      let data = Data(base64Encoded: value), data.count == 32
    else { return nil }
    return data
  }
  static func config(environment: [String: String] = ProcessInfo.processInfo.environment)
    -> UpdateConfig
  { UpdateConfig(environment: environment) }
  static func baseURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
    config(environment: environment).baseURL ?? githubBase
  }

  static func validateManifest(_ data: Data, runningVersion: String, systemVersion: String) throws
    -> UpdateManifest
  {
    let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
    try manifest.validate(runningVersion: runningVersion, systemVersion: systemVersion)
    return manifest
  }
  static func verify(manifestData: Data, signature: Data, key: Data) -> Bool {
    guard key.count == 32,
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
      let signature = Data(base64Encoded: signature), signature.count == 64
    else { return false }
    return publicKey.isValidSignature(signature, for: manifestData)
  }

  static func check(environment: [String: String] = ProcessInfo.processInfo.environment) throws
    -> UpdateManifest?
  {
    operationLock.lock()
    defer { operationLock.unlock() }
    return try checkLocked(environment: environment)
  }
  private static func checkLocked(environment: [String: String]) throws -> UpdateManifest? {
    let cfg = config(environment: environment)
    guard isRelease, let key = cfg.key ?? publicKey else { throw UpdateError.unavailable }
    let base = try requireBase(environment: environment)
    let json = try get(
      base.appendingPathComponent("update.json"), maxBytes: 64 * 1024, idleTimeout: cfg.idleTimeout)
    let sig = try get(
      base.appendingPathComponent("update.json.sig"), maxBytes: 1024, idleTimeout: cfg.idleTimeout)
    guard verify(manifestData: json, signature: sig, key: key) else {
      throw UpdateError.invalidSignature
    }
    let running = cfg.version ?? currentVersion
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let system = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    let manifest = try validateManifest(json, runningVersion: running, systemVersion: system)
    return UpdateVersion.compare(manifest.version, running) == .orderedDescending ? manifest : nil
  }

  static func removeCrashTemps(environment: [String: String] = ProcessInfo.processInfo.environment)
  {
    let home = config(environment: environment).home ?? Token.home
    for url
      in (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil))
      ?? [] where url.lastPathComponent.hasPrefix("update-")
    { try? FileManager.default.removeItem(at: url) }
  }

  /// Swaps the installed app. The caller restarts: Launchd.run exits the process, so a restart in
  /// here would skip the temp folder cleanup.
  static func install(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    progress: ((Int64, Int64) -> Void)? = nil
  ) throws -> UpdateManifest {
    operationLock.lock()
    defer { operationLock.unlock() }
    let cfg = config(environment: environment)
    let home = cfg.home ?? Token.home
    guard let manifest = try checkLocked(environment: environment) else {
      throw UpdateError.invalidManifest("update is not newer than \(cfg.version ?? currentVersion)")
    }
    let base = try requireBase(environment: environment)
    let zipURL: URL
    if cfg.baseURL != nil {
      zipURL = base.appendingPathComponent(manifest.zip)
    } else {
      guard let url = URL(string: "\(releaseBase)v\(manifest.version)/\(manifest.zip)") else {
        throw UpdateError.network("invalid update URL")
      }
      zipURL = url
    }
    let temp = home.appendingPathComponent("update-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
      at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: temp) }
    let archive = temp.appendingPathComponent(manifest.zip)
    try download(
      zipURL, to: archive, maxBytes: manifest.size, idleTimeout: cfg.idleTimeout
    ) { progress?($0, manifest.size) }
    guard
      try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int64
        == manifest.size
    else { throw UpdateError.invalidArchive("download size does not match") }
    let digest = try sha256(file: archive)
    guard digest == manifest.sha256.lowercased() else {
      throw UpdateError.invalidArchive("download checksum does not match")
    }
    try validateZipEntries(archive)
    let unpacked = temp.appendingPathComponent("unpacked")
    try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
    let result = Shell.run(
      executable: URL(fileURLWithPath: "/usr/bin/ditto"),
      arguments: ["-x", "-k", archive.path, unpacked.path], timeout: 60)
    guard result.status == 0 else { throw UpdateError.invalidArchive("could not unpack update") }
    let entries = try FileManager.default.contentsOfDirectory(
      at: unpacked, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard entries.count == 1, let app = entries.first, app.lastPathComponent == "Mackl.app",
      try app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory == true,
      try app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isSymbolicLink != true
    else { throw UpdateError.invalidArchive("archive must contain one real Mackl.app directory") }
    let info = Bundle(url: app)?.infoDictionary
    guard info?["CFBundleIdentifier"] as? String == "com.palashlalwani.mackl",
      info?["CFBundleShortVersionString"] as? String == manifest.version
    else { throw UpdateError.invalidApp("the downloaded app is not Mackl \(manifest.version)") }
    try validateCodeSignature(app)
    let installed = cfg.app ?? Bundle.main.bundleURL
    guard FileManager.default.isWritableFile(atPath: installed.path),
      FileManager.default.isWritableFile(atPath: installed.deletingLastPathComponent().path)
    else { throw UpdateError.notWritable }
    let sibling = installed.deletingLastPathComponent().appendingPathComponent(
      ".Mackl-update-\(UUID().uuidString)")
    do {
      try FileManager.default.copyItem(at: app, to: sibling)
      _ = try FileManager.default.replaceItemAt(installed, withItemAt: sibling)
    } catch {
      try? FileManager.default.removeItem(at: sibling)
      throw UpdateError.install(error.localizedDescription)
    }
    return manifest
  }

  static func runHeadless(environment: [String: String] = ProcessInfo.processInfo.environment)
    -> Never
  {
    do {
      guard environment["MACKL_HOME"]?.isEmpty == false, let run = environment["MACKL_UPDATE_RUN"],
        run == "check" || run == "install"
      else { throw UpdateError.unavailable }
      if run == "install" {
        let manifest = try install(environment: environment)
        print("installed \(manifest.version)")
      } else {
        let manifest = try check(environment: environment)
        print("update \(manifest?.version ?? "none")")
      }
      exit(0)
    } catch {
      print("error: \(error.localizedDescription)")
      exit(1)
    }
  }
  private static func requireBase(environment: [String: String]) throws -> URL {
    let cfg = config(environment: environment)
    let base = cfg.baseURL ?? githubBase
    guard
      base.scheme == "https"
        || (cfg.home != nil && base.scheme == "http" && base.host == "127.0.0.1")
    else { throw UpdateError.network("updates require HTTPS") }
    return base
  }
  private static func get(_ url: URL, maxBytes: Int64, idleTimeout: TimeInterval) throws -> Data {
    try UpdateLoader(maxBytes: maxBytes).load(url, idleTimeout: idleTimeout)
  }
  private static func download(
    _ url: URL, to destination: URL, maxBytes: Int64, idleTimeout: TimeInterval,
    progress: ((Int64) -> Void)?
  ) throws {
    _ = try UpdateLoader(maxBytes: maxBytes, destination: destination, progress: progress)
      .load(url, idleTimeout: idleTimeout)
  }
  private static func sha256(file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
  private static func validateZipEntries(_ archive: URL) throws {
    let result = Shell.run(
      executable: URL(fileURLWithPath: "/usr/bin/unzip"), arguments: ["-Z1", archive.path],
      timeout: 10)
    guard result.status == 0 else { throw UpdateError.invalidArchive("invalid zip") }
    let lines = String(decoding: result.output, as: UTF8.self).split(
      separator: "\n", omittingEmptySubsequences: true)
    guard !lines.isEmpty else { throw UpdateError.invalidArchive("empty zip") }
    for line in lines {
      let path = String(line)
      guard path.hasPrefix("Mackl.app/"), !path.hasPrefix("/"),
        !path.split(separator: "/").contains("..")
      else { throw UpdateError.invalidArchive("archive contains an unsafe path") }
    }
  }
  private static func validateCodeSignature(_ app: URL) throws {
    var running: SecStaticCode?
    var candidate: SecStaticCode?
    let runningStatus = SecStaticCodeCreateWithPath(
      Bundle.main.bundleURL as CFURL, SecCSFlags(), &running)
    let candidateStatus = SecStaticCodeCreateWithPath(app as CFURL, SecCSFlags(), &candidate)
    guard runningStatus == errSecSuccess, candidateStatus == errSecSuccess, let running,
      let candidate
    else {
      Logger(label: "com.palashlalwani.mackl").error(
        "update code signature read failed: running=\(runningStatus) candidate=\(candidateStatus)")
      throw UpdateError.invalidApp("could not read code signatures")
    }
    var requirement: SecRequirement?
    let requirementStatus = SecCodeCopyDesignatedRequirement(running, SecCSFlags(), &requirement)
    guard requirementStatus == errSecSuccess, let requirement else {
      Logger(label: "com.palashlalwani.mackl").error(
        "update code signature requirement failed: status=\(requirementStatus)")
      throw UpdateError.invalidApp("could not read the running app requirement")
    }
    let flags = SecCSFlags(
      rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    let status = SecStaticCodeCheckValidity(candidate, flags, requirement)
    guard status == errSecSuccess else {
      Logger(label: "com.palashlalwani.mackl").error(
        "update code signature validation failed: status=\(status)")
      throw UpdateError.invalidApp("the update was signed by a different certificate")
    }
  }
}

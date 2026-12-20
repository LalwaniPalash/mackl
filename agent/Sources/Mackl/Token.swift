import Foundation

enum Token {
  static var home: URL {
    if let value = ProcessInfo.processInfo.environment["MACKL_HOME"], !value.isEmpty {
      return URL(fileURLWithPath: value, isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Mackl", isDirectory: true)
  }

  static var file: URL { home.appendingPathComponent("token") }

  static func load() throws -> String {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
    if let data = try? Data(contentsOf: file),
      let value = String(data: data, encoding: .utf8),
      value.count == 64,
      value.allSatisfy({ $0.isHexDigit })
    {
      return value.lowercased()
    }

    return try rotate()
  }

  static func rotate() throws -> String {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
    let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
    let value = bytes.map { String(format: "%02x", $0) }.joined()
    try Data(value.utf8).write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    return value
  }

  static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
    let left = Array(lhs.utf8)
    let right = Array(rhs.utf8)
    var result = UInt8(left.count == right.count ? 0 : 1)
    for index in 0..<max(left.count, right.count) {
      let a = index < left.count ? left[index] : 0
      let b = index < right.count ? right[index] : 0
      result |= a ^ b
    }
    return result == 0
  }

  static func pairingURL(host: String, token: String) -> String {
    "https://\(host.trimmingCharacters(in: CharacterSet(charactersIn: ".")))/#t=\(token)"
  }

  static func pairingLink(host: String?) throws -> String {
    guard let host else {
      throw NSError(
        domain: "Mackl", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Tailscale is off or not installed"])
    }
    return pairingURL(host: host, token: try load())
  }

}

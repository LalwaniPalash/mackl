import Foundation

struct MacIdentity {
  let id: String
  let name: String
  init() throws {
    let url = Token.home.appendingPathComponent("mac.id")
    if let data = try? Data(contentsOf: url),
      let value = String(data: data, encoding: .utf8),
      value.count == 32, value.allSatisfy({ $0.isHexDigit })
    {
      id = value
      name = Host.current().localizedName ?? "Mac"
      return
    }
    let value = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    try Data(value.utf8).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    id = value
    name = Host.current().localizedName ?? "Mac"
  }
}

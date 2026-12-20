import Foundation

enum TailscaleState: Equatable {
  case missing
  case signedOut
  case needsServe
  case needsApproval(URL)
  case conflict(String)
  case ready(String)
}

enum Tailscale {
  static let paths = [
    "/opt/homebrew/bin/tailscale",
    "/usr/local/bin/tailscale",
    "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
  ]

  static func executable() -> URL? {
    let candidates =
      ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":")
      .map { String($0) + "/tailscale" } ?? []
    if let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
      return URL(fileURLWithPath: path)
    }
    return paths.map(URL.init(fileURLWithPath:)).first {
      FileManager.default.isExecutableFile(atPath: $0.path)
    }
  }

  static func status() -> [String: Any]? {
    guard let executable = executable() else { return nil }
    let result = Shell.run(
      executable: executable, arguments: ["status", "--json"], timeout: 5, mergeStderr: false)
    guard result.status == 0, !result.timedOut else { return nil }
    return (try? JSONSerialization.jsonObject(with: result.output)) as? [String: Any]
  }

  static func serveStatus() -> [String: Any]? {
    command(["serve", "status", "--json"]).flatMap(parseServe)
  }

  /// A Mac that never used serve can print `null`: that is "no config", not "unreadable".
  static func parseServe(_ data: Data) -> [String: Any]? {
    let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    return json is NSNull ? [:] : json as? [String: Any]
  }

  static func state(status: [String: Any]?, serve: [String: Any]?, executableExists: Bool = true)
    -> TailscaleState?
  {
    guard executableExists else { return .missing }
    guard (status?["BackendState"] as? String) == "Running" else { return .signedOut }
    guard let serve else { return nil }
    let targets = serveTargets(in: serve)
    if let conflict = targets.first(where: { $0 != "http://127.0.0.1:47800" }) {
      return .conflict(conflict)
    }
    guard targets.contains("http://127.0.0.1:47800") else { return .needsServe }
    guard let host = (status?["Self"] as? [String: Any])?["DNSName"] as? String,
      !host.isEmpty
    else { return .signedOut }
    return .ready(host.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
  }

  static func approvalLink(in output: String) -> URL? {
    let pattern = #"https://login\.tailscale\.com/[A-Za-z0-9/?=&._~%-]+"#
    guard let range = output.range(of: pattern, options: .regularExpression) else { return nil }
    return URL(string: String(output[range]))
  }

  static func serveTargets(in value: [String: Any]) -> [String] {
    var result: [String] = []
    if let web = value["Web"] as? [String: Any] {
      for host in web.keys.sorted() where host.hasSuffix(":443") {
        guard let handlers = web[host] as? [String: Any],
          let root = handlers["Handlers"] as? [String: Any],
          let handler = root["/"] as? [String: Any]
        else { continue }
        if let proxy = handler["Proxy"] as? String {
          result.append(proxy)
        } else if let path = handler["Path"] as? String {
          result.append(path)
        } else if let text = handler["Text"] as? String {
          result.append(text)
        }
      }
    }
    if let tcp = value["TCP"] as? [String: Any],
      let port = tcp["443"] as? [String: Any],
      let forward = port["TCPForward"] as? String
    {
      result.append(forward)
    }
    return result
  }

  static func command(_ arguments: [String]) -> Data? {
    guard let executable = executable() else { return nil }
    let result = Shell.run(
      executable: executable, arguments: arguments, timeout: 5, mergeStderr: false)
    guard result.status == 0, !result.timedOut else { return nil }
    return result.output
  }

  static func host() -> String? {
    guard let selfInfo = status()?["Self"] as? [String: Any],
      let name = selfInfo["DNSName"] as? String,
      !name.isEmpty
    else { return nil }
    return name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
  }
}

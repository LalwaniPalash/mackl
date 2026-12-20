import AppKit
import Foundation

enum LoginLaunch: Equatable {
  case agent
  case register
  case wrongFolder
}

enum LoginItem {
  static let label = "com.palashlalwani.mackl"
  static let appURL = URL(fileURLWithPath: "/Applications/Mackl.app")

  static func decision(environment: [String: String], bundleURL: URL) -> LoginLaunch {
    if environment["MACKL_HOME"] != nil || environment["XPC_SERVICE_NAME"] == label {
      return .agent
    }
    return bundleURL.standardizedFileURL.path == appURL.path ? .register : .wrongFolder
  }

  static func plist(appURL: URL = appURL, home: URL = URL(fileURLWithPath: NSHomeDirectory()))
    -> [String: Any]
  {
    let log = home.appendingPathComponent("Library/Logs/Mackl/agent.log").path
    return [
      "Label": label,
      "Program": appURL.appendingPathComponent("Contents/MacOS/Mackl").path,
      "RunAtLoad": true,
      "KeepAlive": true,
      "ProcessType": "Interactive",
      "StandardOutPath": log,
      "StandardErrorPath": log,
    ]
  }

  static func plistXML(appURL: URL = appURL, home: URL = URL(fileURLWithPath: NSHomeDirectory()))
    throws -> Data
  {
    try PropertyListSerialization.data(
      fromPropertyList: plist(appURL: appURL, home: home), format: .xml, options: 0)
  }

  static func plistURL(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> URL {
    home.appendingPathComponent("Library/LaunchAgents/" + label + ".plist")
  }
}

struct LaunchctlRunner: Sendable {
  var run: @Sendable (_ arguments: [String]) throws -> String
  var uid: String = "\(getuid())"

  func job(_ arguments: String...) throws -> String {
    try run(arguments + ["gui/\(uid)/\(LoginItem.label)"])
  }

  static let live = LaunchctlRunner { arguments in
    let result = Shell.run(
      executable: URL(fileURLWithPath: "/bin/launchctl"), arguments: arguments, timeout: 5)
    let text = String(decoding: result.output, as: UTF8.self)
    guard result.status == 0, !result.timedOut else {
      throw NSError(
        domain: "launchctl", code: Int(result.status),
        userInfo: [
          NSLocalizedDescriptionKey: result.timedOut ? "launchctl timed out" : text
        ])
    }
    return text
  }
}

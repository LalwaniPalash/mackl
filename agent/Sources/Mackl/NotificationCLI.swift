import Foundation

enum NotificationCLI {
  static func run(arguments: [String], input: Data? = nil) {
    let message = message(arguments: arguments, input: input)
    guard shouldNotify() else { return }
    let home = URL(
      fileURLWithPath: ProcessInfo.processInfo.environment["MACKL_HOME"]
        ?? "\(NSHomeDirectory())/Library/Application Support/Mackl")
    guard let token = try? String(contentsOf: home.appendingPathComponent("token"), encoding: .utf8)
    else { return }
    post(message: message, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  static func message(arguments: [String], input: Data?) -> (String, String) {
    if arguments.first == "--hook" {
      let object = input.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      let path =
        (object?["cwd"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        ?? ProcessInfo.processInfo.environment["CLAUDE_PROJECT_DIR"].flatMap {
          $0.isEmpty ? nil : $0
        }
      let project =
        path.map { URL(fileURLWithPath: $0).lastPathComponent }.flatMap {
          $0.isEmpty ? nil : $0
        } ?? "Claude Code"
      return (
        "Claude Code",
        (object?["message"] as? String) ?? "Done in \(project)"
      )
    }
    return (
      arguments.first.map { $0.isEmpty ? "Mackl" : $0 } ?? "Mackl",
      arguments.dropFirst().first ?? ""
    )
  }

  static func limited(_ message: (String, String)) -> Data? {
    let title = String(message.0.prefix(80))
    let body = String(message.1.prefix(300))
    return try? JSONSerialization.data(withJSONObject: [
      "title": title.isEmpty ? "Mackl" : title, "body": body.isEmpty ? " " : body,
    ])
  }

  private static func shouldNotify() -> Bool {
    guard ProcessInfo.processInfo.environment["MACKL_NOTIFY_ALWAYS"] != "1" else { return true }
    let idle =
      command("/usr/sbin/ioreg", ["-c", "IOHIDSystem"]).split(separator: "\n").first(where: {
        $0.contains("HIDIdleTime")
      }).flatMap { Int($0.split(separator: " ").last ?? "0") }.map { $0 / 1_000_000_000 } ?? 0
    let video =
      command("/usr/bin/pmset", ["-g", "assertions"]).split(separator: "\n").first(where: {
        $0.contains("PreventUserIdleDisplaySleep")
      }).flatMap { Int($0.split(separator: " ").last ?? "0") } ?? 0
    let away = Int(ProcessInfo.processInfo.environment["MACKL_AWAY_SECONDS"] ?? "120") ?? 120
    return idle >= away && video == 0
  }

  private static func command(_ path: String, _ arguments: [String]) -> String {
    String(
      decoding: Shell.run(
        executable: URL(fileURLWithPath: path), arguments: arguments, timeout: 5,
        mergeStderr: false
      ).output,
      as: UTF8.self)
  }

  private static func post(message: (String, String), token: String) {
    guard let data = limited(message),
      let url = URL(
        string:
          "http://127.0.0.1:\(ProcessInfo.processInfo.environment["MACKL_PORT"] ?? "47800")/api/notify"
      )
    else { return }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.httpBody = data
    request.timeoutInterval = 5
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let semaphore = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: request) { _, _, _ in semaphore.signal() }.resume()
    _ = semaphore.wait(timeout: .now() + 5)
  }
}

import Darwin
import Foundation

struct ShellResult: Sendable {
  let status: Int32
  let output: Data
  let timedOut: Bool
}

enum Shell {
  static func run(
    executable: URL, arguments: [String], timeout: TimeInterval, mergeStderr: Bool = true
  ) -> ShellResult {
    let process = Process()
    let stdout = Pipe()
    let stderr = mergeStderr ? nil : Pipe()
    process.executableURL = executable
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = stdout
    process.standardError = stderr ?? stdout

    do { try process.run() } catch {
      return ShellResult(status: -1, output: Data(), timedOut: false)
    }

    let lock = NSLock()
    let group = DispatchGroup()
    var output = Data()
    func drain(_ pipe: Pipe, keep: Bool) {
      group.enter()
      DispatchQueue.global(qos: .utility).async {
        while case let data = pipe.fileHandleForReading.availableData, !data.isEmpty {
          guard keep else { continue }
          lock.lock()
          output.append(data)
          lock.unlock()
        }
        group.leave()
      }
    }
    drain(stdout, keep: true)
    if let stderr { drain(stderr, keep: false) }

    let deadline = Date().addingTimeInterval(timeout)
    var timedOut = false
    while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    if process.isRunning {
      timedOut = true
      process.terminate()
      let killDeadline = Date().addingTimeInterval(0.5)
      while process.isRunning && Date() < killDeadline { Thread.sleep(forTimeInterval: 0.01) }
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
      process.waitUntilExit()
    }
    // Bounded: a grandchild that inherited the pipe can keep it open after the process exits.
    _ = group.wait(timeout: .now() + 1)
    lock.lock()
    defer { lock.unlock() }
    return ShellResult(status: process.terminationStatus, output: output, timedOut: timedOut)
  }
}

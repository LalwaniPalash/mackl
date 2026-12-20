import AppKit
import Foundation
import Logging
import SwiftUI

@main
@MainActor
final class MacklApp: NSObject, NSApplicationDelegate {
  private var signalSources: [DispatchSourceSignal] = []

  static func main() {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if let command = arguments.first, !command.hasPrefix("-"),
      !["pair", "setup", "on", "off", "unpair", "notify", "login-item"].contains(command)
    {
      fputs("usage: Mackl [pair|setup|on|off|unpair|notify]\n", stderr)
      exit(2)
    }
    if arguments.first == "notify" {
      NotificationCLI.run(
        arguments: Array(arguments.dropFirst()),
        input: arguments.dropFirst().first == "--hook"
          ? FileHandle.standardInput.readDataToEndOfFile() : nil)
      exit(0)
    }
    if arguments.first == "login-item" {
      do { FileHandle.standardOutput.write(try LoginItem.plistXML()) } catch {
        fputs("Mackl login-item: \(error)\n", stderr)
        exit(1)
      }
      exit(0)
    }
    if ProcessInfo.processInfo.environment["MACKL_UPDATE_RUN"] != nil
      && ProcessInfo.processInfo.environment["MACKL_HOME"] != nil
    {
      Updater.runHeadless()
    }
    if arguments.first == "pair" {
      do {
        let link = try Token.pairingLink(host: Tailscale.host())
        print(QRCode.terminal(link: link))
        exit(0)
      } catch {
        fputs("Mackl pair: \(error)\n", stderr)
        exit(1)
      }
    }
    if CommandLine.arguments.dropFirst().first == "setup" {
      DistributedNotificationCenter.default().postNotificationName(
        .macklShowSetup, object: Token.home.path, userInfo: nil, deliverImmediately: true)
      exit(0)
    }
    if let command = CommandLine.arguments.dropFirst().first, command == "on" || command == "off" {
      DistributedNotificationCenter.default().postNotificationName(
        command == "on" ? .macklResumeRequested : .macklPauseRequested, object: Token.home.path,
        userInfo: nil, deliverImmediately: true)
      exit(0)
    }
    if CommandLine.arguments.dropFirst().first == "unpair" {
      DistributedNotificationCenter.default().postNotificationName(
        .macklUnpairRequested, object: Token.home.path, userInfo: nil, deliverImmediately: true)
      exit(0)
    }
    if let path = ProcessInfo.processInfo.environment["MACKL_SETUP_SNAPSHOT"] {
      let renderer = ImageRenderer(content: SetupView.snapshot())
      guard let image = renderer.nsImage,
        let data = NSBitmapImageRep(data: image.tiffRepresentation!)?.representation(
          using: .png, properties: [:])
      else { exit(1) }
      do { try data.write(to: URL(fileURLWithPath: path)) } catch { exit(1) }
      print("snapshot-height=\(image.size.height)")
      exit(0)
    }
    if let directory = ProcessInfo.processInfo.environment["MACKL_ICON_SNAPSHOT_DIR"] {
      let url = URL(fileURLWithPath: directory, isDirectory: true)
      try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      for (name, paused, badged) in [
        ("idle", false, false), ("badged", false, true), ("paused", true, false),
      ] {
        guard let image = MenuBarController.iconImage(paused: paused, badged: badged),
          let tiff = image.tiffRepresentation,
          let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { exit(1) }
        try? data.write(to: url.appendingPathComponent("\(name).png"))
      }
      print("icon-snapshots=\(directory)")
      exit(0)
    }
    if ProcessInfo.processInfo.environment["MACKL_SETUP_RUN"] == "1",
      ProcessInfo.processInfo.environment["MACKL_HOME"] != nil
    {
      let result = SetupModel.runSetupForTest()
      print("state=\(String(describing: result.0)) error=\(result.1 ?? "")")
      exit(0)
    }
    let testing =
      arguments.contains("-XCTest")
      || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    let mode: LoginLaunch =
      testing
      ? .agent
      : LoginItem.decision(
        environment: ProcessInfo.processInfo.environment, bundleURL: Bundle.main.bundleURL)
    if mode == .wrongFolder {
      startupAlert(message: "Drag Mackl to Applications first")
      exit(1)
    }
    if mode == .register {
      registerLoginItem()
      exit(0)
    }
    let application = NSApplication.shared
    let delegate = MacklApp()
    application.delegate = delegate
    application.run()
  }

  private static func registerLoginItem() {
    do {
      let plistURL = LoginItem.plistURL()
      try FileManager.default.createDirectory(
        at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.createDirectory(
        at: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Mackl"),
        withIntermediateDirectories: true)
      try LoginItem.plistXML().write(to: plistURL, options: .atomic)
      let runner = LaunchctlRunner.live
      if (try? runner.job("print")) != nil {
        _ = try runner.job("kickstart", "-k")
      } else {
        _ = try runner.run(["bootstrap", "gui/\(getuid())", plistURL.path])
      }
      var healthy = false
      for _ in 0..<10 {
        if let url = URL(string: "http://127.0.0.1:47800/healthz"),
          (try? Data(contentsOf: url)) != nil
        {
          healthy = true
          break
        }
        Thread.sleep(forTimeInterval: 1)
      }
      guard healthy else {
        throw NSError(
          domain: "Mackl", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "Mackl did not become healthy within 10 seconds"])
      }
      DistributedNotificationCenter.default().postNotificationName(
        .macklShowSetup, object: Token.home.path, userInfo: nil, deliverImmediately: true)
    } catch {
      startupAlert(message: "Mackl could not start", informativeText: error.localizedDescription)
      exit(1)
    }
  }

  private static func startupAlert(message: String, informativeText: String? = nil) {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    application.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = informativeText ?? ""
    alert.runModal()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    Updater.removeCrashTemps()
    MenuBarController.shared.start()
    DistributedNotificationCenter.default().addObserver(
      forName: .macklShowSetup, object: Token.home.path, queue: .main
    ) {
      [weak self] _ in
      self?.showSetup()
    }
    if shouldShowSetup(
      missing: Permissions.missing(
        fake: ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1"))
    {
      // The status item needs a run-loop turn to get a frame before a popover can anchor to it.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showSetup() }
    }
    signalSources = [SIGTERM, SIGINT].map(Self.exitOnSignal)
    Task.detached { await Self.launch() }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showSetup()
    return true
  }

  @MainActor private func showSetup() {
    Logger(label: "com.palashlalwani.mackl").notice("setup panel shown")
    MenuBarController.shared.openPanel()
  }

  private static func launch() async {
    let logger = Logger(label: "com.palashlalwani.mackl")
    do {
      _ = try Token.load()
      let missing = Permissions.missing(
        fake: ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1")
      let status = StatusFile(
        version: "1", preset: "auto", permissions: Self.permissionMap(missing: missing))
      await status.write()
      await status.start()
      if !missing.isEmpty { Permissions.request() }
      Task.detached { await Self.refreshPermissions(status: status) }
      try await Server(status: status).run()
    } catch {
      logger.error("agent stopped: \(String(describing: error))")
    }
  }

  private static func refreshPermissions(status: StatusFile) async {
    while !Task.isCancelled {
      let missing = Permissions.missing(
        fake: ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1")
      let paused = SettingsStore.load().paused
      await status.update(
        state: paused ? "off" : (missing.isEmpty ? nil : "error"),
        permissions: Self.permissionMap(missing: missing),
        lastError: paused || missing.isEmpty ? nil : "Missing permission", paused: paused)
      try? await Task.sleep(for: .seconds(5))
    }
  }

  /// launchd stops the agent with SIGTERM; without this the process ignores it until SIGKILL.
  /// ponytail: exits without releasing a held mouse button; route through Server if that bites.
  private static func exitOnSignal(_ number: Int32) -> DispatchSourceSignal {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { exit(0) }
    source.resume()
    return source
  }

  private static func permissionMap(missing: [String]) -> [String: Bool] {
    ["screen": !missing.contains("screen"), "accessibility": !missing.contains("accessibility")]
  }
}

extension Notification.Name {
  static let macklShowSetup = Notification.Name("com.palashlalwani.mackl.showSetup")
  static let macklTokenDidRotate = Notification.Name("com.palashlalwani.mackl.tokenDidRotate")
  static let macklUnpairRequested = Notification.Name("com.palashlalwani.mackl.unpairRequested")
  static let macklPauseRequested = Notification.Name("com.palashlalwani.mackl.pauseRequested")
  static let macklResumeRequested = Notification.Name("com.palashlalwani.mackl.resumeRequested")
}

func shouldShowSetup(missing: [String]) -> Bool { !missing.isEmpty }

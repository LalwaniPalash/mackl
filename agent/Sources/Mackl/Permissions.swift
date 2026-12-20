import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum Permissions {
  static func open(pane: String) {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
  }
  static func missing(fake: Bool = false) -> [String] {
    if fake { return [] }
    var result: [String] = []
    if !CGPreflightScreenCaptureAccess() { result.append("screen") }
    // Posting input is checked on its own: it can be refused while Accessibility still reads as on.
    if !CGPreflightPostEventAccess()
      || (isInstalled(bundleURL: Bundle.main.bundleURL) && !axTrusted)
    {
      result.append("accessibility")
    }
    return result
  }

  private static var axTrusted: Bool { AXIsProcessTrusted() }

  /// macOS keeps one grant per bundle id. When a test build asks for Accessibility, or only calls
  /// AXIsProcessTrusted, macOS replaces the installed app's grant with one that is switched off.
  static func isInstalled(bundleURL: URL) -> Bool {
    bundleURL.standardizedFileURL.path == LoginItem.appURL.path
  }

  /// Without Accessibility the phone can still watch the screen and use the terminal. Refusing the
  /// session would lock out someone who is away from the Mac.
  static func blocksSession(missing: [String]) -> Bool { missing.contains("screen") }

  static func request() {
    guard isInstalled(bundleURL: Bundle.main.bundleURL) else { return }
    if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
    if !axTrusted {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
  }
}

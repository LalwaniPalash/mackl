import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit

struct WindowInfo: Codable, Equatable, Sendable {
  let id: Int
  let app: String
  let title: String
  let frame: CGRect
  var width: Int { max(1, Int(frame.width.rounded())) }
  var height: Int { max(1, Int(frame.height.rounded())) }
}

enum SourceUpdate: Equatable {
  case keep, gone, resized
  case moved(WindowInfo)
}

enum WindowSource {
  /// What the status tick does with the chosen window, given the current on-screen list.
  static func update(current: WindowInfo, in list: [WindowInfo]) -> SourceUpdate {
    guard let found = list.first(where: { $0.id == current.id }) else { return .gone }
    if found.width != current.width || found.height != current.height { return .resized }
    return found.frame == current.frame ? .keep : .moved(found)
  }

  static let fakeWindows = [
    WindowInfo(
      id: 1, app: "FakeApp", title: "Left", frame: CGRect(x: 0, y: 0, width: 600, height: 400)),
    WindowInfo(
      id: 2, app: "FakeApp", title: "Right", frame: CGRect(x: 700, y: 300, width: 400, height: 300)),
  ]

  static func list() async throws -> [WindowInfo] {
    if ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1" { return fakeWindows }
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    return content.windows.compactMap { window in
      let app = window.owningApplication?.applicationName ?? ""
      let title = window.title ?? ""
      let frame = window.frame
      guard window.windowLayer == 0, !app.isEmpty || !title.isEmpty, app != "Mackl",
        frame.width >= 200, frame.height >= 150
      else { return nil }
      return WindowInfo(id: Int(window.windowID), app: app, title: title, frame: frame)
    }.prefix(40).map { $0 }
  }

  static func raise(windowID: Int) async {
    func failed(_ reason: String) { NSLog("failed to raise window %d: %@", windowID, reason) }
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      guard let window = content.windows.first(where: { Int($0.windowID) == windowID }),
        let application = window.owningApplication
      else {
        failed("window or owner not found")
        return
      }
      let pid = application.processID
      let app = AXUIElementCreateApplication(pid)
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
        let windows = value as? [AXUIElement]
      else {
        failed("AX windows unavailable")
        return
      }
      for axWindow in windows {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard
          AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &positionValue)
            == .success,
          AXUIElementCopyAttributeValue(axWindow, kAXSizeAttribute as CFString, &sizeValue)
            == .success
        else { continue }
        guard let positionValue, CFGetTypeID(positionValue) == AXValueGetTypeID(),
          let sizeValue, CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { continue }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
          AXValueGetValue(sizeValue as! AXValue, .cgSize, &dimensions),
          framesMatch(CGRect(origin: origin, size: dimensions), window.frame)
        else { continue }
        guard AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString) == .success else {
          failed("AXRaise failed")
          return
        }
        NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps]
        )
        return
      }
      failed("matching AX window not found")
    } catch {
      failed(String(describing: error))
    }
  }

  /// AX and ScreenCaptureKit round window frames differently; allow a 2 pt difference.
  static func framesMatch(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
      && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
  }
}

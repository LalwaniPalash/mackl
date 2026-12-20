import CoreGraphics
import Foundation
import IOKit.pwr_mgt

/// Which display to stream, and a callback when the set of displays changes (lid opened/closed, monitor plugged,
/// macOS switching to its own headless display). Lid closed: macOS draws only displays it owns; displays an app
/// creates with CGVirtualDisplay are never drawn there (measured 2026-12-18), so none are created.
enum Displays {
  /// macOS's own stand-in when no real screen is attached ("unkn"/"virt", 1920x1080).
  static func isHeadless(_ id: CGDirectDisplayID) -> Bool {
    CGDisplayVendorNumber(id) == 0x756E_6B6E && CGDisplayModelNumber(id) == 0x7669_7274
  }

  static func pick(main: CGDirectDisplayID, active: [CGDirectDisplayID]) -> CGDirectDisplayID? {
    active.contains(main) ? main : active.first
  }

  static func active() -> [CGDirectDisplayID] {
    var count: UInt32 = 0
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    CGGetActiveDisplayList(UInt32(ids.count), &ids, &count)
    return Array(ids.prefix(Int(count)))
  }

  static func current() -> CGDirectDisplayID? { pick(main: CGMainDisplayID(), active: active()) }

  /// A screen that went dark from idling is not an active display, and posted input does not turn it back on (measured
  /// 2026-12-19). Declaring user activity does. Does nothing for a closed lid: macOS refuses the wake there.
  static func wakeIfDark() {
    guard current() == nil else { return }
    var assertion: IOPMAssertionID = 0
    IOPMAssertionDeclareUserActivity(
      "Mackl phone activity" as CFString, kIOPMUserActiveLocal, &assertion)
  }

  /// For connecting: wakes the screen and waits up to 5 s for it.
  static func wakeAndWait() async {
    wakeIfDark()
    for _ in 0..<25 where current() == nil { try? await Task.sleep(for: .milliseconds(200)) }
  }

  // Touched only on the main queue.
  nonisolated(unsafe) private static var onChange: (@Sendable () -> Void)?
  nonisolated(unsafe) private static var pending: DispatchWorkItem?

  /// Calls `handler` on main, 1 s after the last display reconfiguration (macOS sends several per change).
  static func observe(_ handler: @escaping @Sendable () -> Void) {
    DispatchQueue.main.async {
      if onChange == nil { CGDisplayRegisterReconfigurationCallback(callback, nil) }
      onChange = handler
    }
  }

  private static let callback: CGDisplayReconfigurationCallBack = { _, flags, _ in
    guard !flags.contains(.beginConfigurationFlag) else { return }
    DispatchQueue.main.async {
      pending?.cancel()
      let work = DispatchWorkItem { onChange?() }
      pending = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
  }
}

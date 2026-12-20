import AppKit

/// Mac side of the shared clipboard (protocol.md, "Clipboard").
/// Dry-run uses a private pasteboard so tests never touch the real one.
final class Clipboard: @unchecked Sendable {
  static let maxBytes = 60 * 1024
  private static let secretTypes: Set<NSPasteboard.PasteboardType> = [
    .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
  ]

  private let board: NSPasteboard
  private var seen = -1  // guarded by lock: set() and takeChange() run on different tasks
  private let lock = NSLock()

  init(dryRun: Bool = ProcessInfo.processInfo.environment["MACKL_DRY_INPUT"] == "1") {
    board = dryRun ? NSPasteboard(name: .init("com.palashlalwani.mackl.test")) : .general
  }

  /// Phone -> Mac. Marks the change as seen so it is not echoed back.
  func set(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    board.clearContents()
    board.setString(text, forType: .string)
    seen = board.changeCount
  }

  /// Mac -> phone: text copied since the last call, or nil.
  func takeChange() -> String? {
    lock.lock()
    defer { lock.unlock() }
    let count = board.changeCount
    guard count != seen else { return nil }
    seen = count
    if !Self.secretTypes.isDisjoint(with: board.types ?? []) { return nil }
    guard let text = board.string(forType: .string), !text.isEmpty,
      text.utf8.count <= Self.maxBytes
    else { return nil }
    return text
  }

  /// New phone connection: send the current clipboard once.
  func resend() {
    lock.lock()
    defer { lock.unlock() }
    seen = -1
  }
}

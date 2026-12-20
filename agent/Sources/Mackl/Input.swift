import CoreGraphics
import Foundation

enum InputMessage: Codable, Equatable, Sendable {
  case move(x: Double, y: Double)
  case moveBy(dx: Double, dy: Double)
  case down(b: Int)
  case up(b: Int)
  case click(b: Int, n: Int)
  case scroll(dx: Double, dy: Double)
  case key(code: String, down: Bool, mods: [String])
  case text(String)
  case zoom(Double)
  case quality(String)
  case power(action: String, on: Bool?, sticky: Bool?)
  case clip(String)
  case audio(Bool)
  case push(PushSubscription)
  case windows
  case source(Int?)

  enum CodingKeys: String, CodingKey {
    case t, x, y, dx, dy, b, n, code, down, mods, s, scale, preset, a, on, sticky, sub, vapid,
      window
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let type = try c.decode(String.self, forKey: .t)

    func number(_ key: CodingKeys) throws -> Double {
      let value = try c.decode(Double.self, forKey: key)
      guard value.isFinite else {
        throw DecodingError.dataCorruptedError(
          forKey: key, in: c, debugDescription: "non-finite number")
      }
      return value
    }

    func button() throws -> Int {
      let value = try c.decode(Int.self, forKey: .b)
      guard (0...2).contains(value) else {
        throw DecodingError.dataCorruptedError(
          forKey: .b, in: c, debugDescription: "invalid button")
      }
      return value
    }

    switch type {
    case "move": self = .move(x: try number(.x), y: try number(.y))
    case "moveBy": self = .moveBy(dx: try number(.dx), dy: try number(.dy))
    case "down": self = .down(b: try button())
    case "up": self = .up(b: try button())
    case "click":
      let count = try c.decode(Int.self, forKey: .n)
      guard (1...3).contains(count) else {
        throw DecodingError.dataCorruptedError(
          forKey: .n, in: c, debugDescription: "invalid click count")
      }
      self = .click(b: try button(), n: count)
    case "scroll": self = .scroll(dx: try number(.dx), dy: try number(.dy))
    case "key":
      let mods = try c.decode([String].self, forKey: .mods)
      guard mods.allSatisfy(["meta", "ctrl", "alt", "shift"].contains) else {
        throw DecodingError.dataCorruptedError(
          forKey: .mods, in: c, debugDescription: "invalid modifier")
      }
      self = .key(
        code: try c.decode(String.self, forKey: .code),
        down: try c.decode(Bool.self, forKey: .down), mods: mods)
    case "text":
      let value = try c.decode(String.self, forKey: .s)
      guard value.utf8.count <= 4096 else {
        throw DecodingError.dataCorruptedError(forKey: .s, in: c, debugDescription: "text too long")
      }
      self = .text(value)
    case "clip":
      let value = try c.decode(String.self, forKey: .s)
      guard value.utf8.count <= Clipboard.maxBytes else {
        throw DecodingError.dataCorruptedError(forKey: .s, in: c, debugDescription: "clip too long")
      }
      self = .clip(value)
    case "audio": self = .audio(try c.decode(Bool.self, forKey: .on))
    case "windows": self = .windows
    case "source": self = .source(try c.decodeIfPresent(Int.self, forKey: .window))
    case "push":
      let sub = try c.decode(PushSubscription.self, forKey: .sub)
      self = .push(
        PushSubscription(
          endpoint: sub.endpoint, keys: sub.keys,
          vapid: try c.decodeIfPresent(VapidPair.self, forKey: .vapid)))
    case "zoom": self = .zoom(try number(.scale))
    case "quality":
      let preset = try c.decode(String.self, forKey: .preset)
      guard Preset.values[preset] != nil else {
        throw DecodingError.dataCorruptedError(
          forKey: .preset, in: c, debugDescription: "invalid preset")
      }
      self = .quality(preset)
    case "power":
      self = .power(
        action: try c.decode(String.self, forKey: .a),
        on: try c.decodeIfPresent(Bool.self, forKey: .on),
        sticky: try c.decodeIfPresent(Bool.self, forKey: .sticky))
    default:
      throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "unknown input")
    }
  }

  func encode(to encoder: Encoder) throws {
    throw EncodingError.invalidValue(self, .init(codingPath: [], debugDescription: "inbound only"))
  }
}

enum KeyCode {
  static let table: [String: CGKeyCode] = [
    "KeyA": 0, "KeyB": 11, "KeyC": 8, "KeyD": 2, "KeyE": 14, "KeyF": 3,
    "KeyG": 5, "KeyH": 4, "KeyI": 34, "KeyJ": 38, "KeyK": 40, "KeyL": 37,
    "KeyM": 46, "KeyN": 45, "KeyO": 31, "KeyP": 35, "KeyQ": 12, "KeyR": 15,
    "KeyS": 1, "KeyT": 17, "KeyU": 32, "KeyV": 9, "KeyW": 13, "KeyX": 7,
    "KeyY": 16, "KeyZ": 6, "Enter": 36, "Space": 49, "ArrowLeft": 123,
    "ArrowRight": 124, "ArrowUp": 126, "ArrowDown": 125, "Digit1": 18,
    "Escape": 53, "Backspace": 51, "Tab": 48,
    "F1": 122, "F2": 120, "F3": 99, "F4": 118, "F5": 96, "F6": 97,
    "F7": 98, "F8": 100, "F9": 101, "F10": 109, "F11": 103, "F12": 111,
  ]

  static func isFunctionKey(_ code: String) -> Bool {
    code.count >= 2 && code.count <= 3 && code.first == "F" && Int(code.dropFirst()) != nil
  }

  static func flags(_ modifiers: [String]) -> CGEventFlags {
    modifiers.reduce(into: []) { flags, modifier in
      if modifier == "meta" { flags.insert(.maskCommand) }
      if modifier == "ctrl" { flags.insert(.maskControl) }
      if modifier == "alt" { flags.insert(.maskAlternate) }
      if modifier == "shift" { flags.insert(.maskShift) }
    }
  }
}

enum Coordinates {
  static func point(x: Double, y: Double, size: CGSize) -> CGPoint {
    CGPoint(x: min(1, max(0, x)) * size.width, y: min(1, max(0, y)) * size.height)
  }

  static func clamp(_ point: CGPoint, size: CGSize) -> CGPoint {
    CGPoint(x: min(size.width, max(0, point.x)), y: min(size.height, max(0, point.y)))
  }

  static func clamp(_ point: CGPoint, frame: CGRect) -> CGPoint {
    CGPoint(
      x: min(frame.maxX, max(frame.minX, point.x)), y: min(frame.maxY, max(frame.minY, point.y)))
  }

  static func windowPoint(x: Double, y: Double, frame: CGRect, display: CGRect) -> CGPoint {
    clamp(
      CGPoint(
        x: frame.minX + min(1, max(0, x)) * frame.width,
        y: frame.minY + min(1, max(0, y)) * frame.height), frame: display)
  }

  static func displayPoint(x: Double, y: Double, bounds: CGRect) -> CGPoint {
    CGPoint(
      x: bounds.minX + min(1, max(0, x)) * bounds.width,
      y: bounds.minY + min(1, max(0, y)) * bounds.height)
  }
}

final class Input: @unchecked Sendable {
  private var cursor = CGPoint.zero
  private var size = CGSize.zero
  private var displayBounds = CGRect.zero
  private var sourceFrame: CGRect?
  private var buttons = Set<Int>()
  private let dryRun: Bool
  private let logURL: URL

  init() {
    dryRun = ProcessInfo.processInfo.environment["MACKL_DRY_INPUT"] == "1"
    logURL = Token.home.appendingPathComponent("input.log")
  }

  var normalizedCursor: CGPoint {
    guard size.width > 0, size.height > 0 else { return .zero }
    return CGPoint(
      x: (cursor.x - displayBounds.minX) / size.width,
      y: (cursor.y - displayBounds.minY) / size.height)
  }

  func setDisplay(id: CGDirectDisplayID, bounds: CGRect) {
    displayBounds = bounds
    size = bounds.size
    cursor = Coordinates.clamp(cursor, frame: bounds)
  }

  func setSourceFrame(_ frame: CGRect?) { sourceFrame = frame }

  func raiseSource(_ windowID: Int?) async {
    guard let windowID else { return }
    if dryRun {
      guard let data = try? JSONSerialization.data(withJSONObject: ["raised": windowID]) else {
        return
      }
      appendLog(data)
      return
    }
    await WindowSource.raise(windowID: windowID)
  }

  func logDecodedMessage(_ data: Data) {
    guard ProcessInfo.processInfo.environment["MACKL_DRY_INPUT"] == "1" else { return }
    try? FileManager.default.createDirectory(at: Token.home, withIntermediateDirectories: true)
    if let handle = try? FileHandle(forWritingTo: Token.home.appendingPathComponent("input.log")) {
      handle.seekToEndOfFile()
      handle.write(data)
      handle.write(Data([10]))
      try? handle.close()
    } else {
      var output = data
      output.append(10)
      try? output.write(to: Token.home.appendingPathComponent("input.log"), options: .atomic)
    }
  }

  func handle(_ message: InputMessage) -> String? {
    switch message {
    case .move(let x, let y):
      if let frame = sourceFrame {
        cursor = Coordinates.windowPoint(x: x, y: y, frame: frame, display: displayBounds)
      } else {
        cursor = Coordinates.displayPoint(x: x, y: y, bounds: displayBounds)
      }
      logMappedMove()
      postMouse(.mouseMoved, button: .left, clickState: 0)
    case .moveBy(let dx, let dy):
      let next = CGPoint(x: cursor.x + dx, y: cursor.y + dy)
      cursor =
        sourceFrame.map { Coordinates.clamp(next, frame: $0) }
        ?? Coordinates.clamp(next, frame: displayBounds)
      logMappedMove()
      postMouse(buttons.isEmpty ? .mouseMoved : .leftMouseDragged, button: .left, clickState: 0)
    case .down(let button):
      buttons.insert(button)
      postMouse(mouseType(.down, button: button), button: mouseButton(button), clickState: 1)
    case .up(let button):
      buttons.remove(button)
      postMouse(mouseType(.up, button: button), button: mouseButton(button), clickState: 1)
    case .click(let button, let count):
      postMouse(mouseType(.down, button: button), button: mouseButton(button), clickState: count)
      postMouse(mouseType(.up, button: button), button: mouseButton(button), clickState: count)
    case .scroll(let dx, let dy): postScroll(dx: dx, dy: dy)
    case .key(let code, let isDown, let modifiers):
      return postKey(code: code, down: isDown, modifiers: modifiers)
    case .text(let value): postText(value)
    case .zoom, .quality, .power, .clip, .audio, .push, .windows, .source: break
    }
    return nil
  }

  private func logMappedMove() {
    guard dryRun,
      let data = try? JSONSerialization.data(withJSONObject: [
        "mapped": ["x": cursor.x, "y": cursor.y]
      ])
    else { return }
    appendLog(data)
  }

  private func appendLog(_ data: Data) {
    try? FileManager.default.createDirectory(at: Token.home, withIntermediateDirectories: true)
    if let handle = try? FileHandle(forWritingTo: logURL) {
      handle.seekToEndOfFile()
      handle.write(data)
      handle.write(Data([10]))
      try? handle.close()
    } else {
      try? (data + Data([10])).write(to: logURL, options: .atomic)
    }
  }

  func releaseHeld() {
    for button in buttons {
      postMouse(mouseType(.up, button: button), button: mouseButton(button), clickState: 1)
    }
    buttons.removeAll()
  }

  private func postMouse(_ type: CGEventType, button: CGMouseButton, clickState: Int) {
    guard !dryRun,
      let event = CGEvent(
        mouseEventSource: nil, mouseType: type, mouseCursorPosition: cursor, mouseButton: button)
    else { return }
    event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
    event.post(tap: .cghidEventTap)
  }

  private func postScroll(dx: Double, dy: Double) {
    guard !dryRun else { return }
    CGEvent(
      scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(-dy),
      wheel2: Int32(dx), wheel3: 0)?.post(tap: .cghidEventTap)
  }

  private func postKey(code: String, down: Bool, modifiers: [String]) -> String? {
    guard let key = KeyCode.table[code] else { return "unknown key code" }
    guard !dryRun, let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
    else { return nil }
    event.flags = KeyCode.flags(modifiers)
    if code.hasPrefix("Arrow") {
      // Real arrow keys carry these; without them Ctrl+arrow does not switch Spaces.
      event.flags.formUnion([.maskSecondaryFn, .maskNumericPad])
    } else if KeyCode.isFunctionKey(code) {
      // Real F-keys carry fn; without it system shortcuts (F11 Show Desktop) do not fire.
      event.flags.formUnion(.maskSecondaryFn)
    }
    event.post(tap: .cghidEventTap)
    return nil
  }

  private func postText(_ value: String) {
    guard !dryRun, var characters = Optional(Array(value.utf16)),
      let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
    else { return }
    event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: &characters)
    event.post(tap: .cghidEventTap)
  }

  private func mouseButton(_ value: Int) -> CGMouseButton {
    value == 1 ? .right : value == 2 ? .center : .left
  }

  private func mouseType(_ direction: MouseDirection, button: Int) -> CGEventType {
    switch (direction, button) {
    case (.down, 0): return .leftMouseDown
    case (.up, 0): return .leftMouseUp
    case (.down, 1): return .rightMouseDown
    case (.up, 1): return .rightMouseUp
    case (.down, 2): return .otherMouseDown
    default: return .otherMouseUp
    }
  }
}

private enum MouseDirection { case down, up }

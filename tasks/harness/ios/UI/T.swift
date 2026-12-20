import XCTest
final class T: XCTestCase {
  var s = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
  let env = ProcessInfo.processInfo.environment
  func shot(_ n: String) { sleep(2)
    if s.buttons["Continue"].exists { s.buttons["Continue"].firstMatch.tap(); sleep(2) }
    let k = s.keyboards.firstMatch
    let esc = s.webViews.staticTexts["esc"].firstMatch, b = s.webViews.buttons["esc"].firstMatch
    print("STATE \(n) keyboard=\(k.exists ? "\(k.frame)" : "none") escText=\(esc.exists ? "\(esc.frame)" : "none") escBtn=\(b.exists ? "\(b.frame)" : "none")")
    try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: env["OUT"]! + "-\(n).png")) }
  func el(_ l: String) -> XCUIElement { s.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", l)).firstMatch }
  func tapMid(_ e: XCUIElement, _ name: String, dx: CGFloat = 0.5) {
    guard e.waitForExistence(timeout: 8) else { print("STATE missing \(name)"); return }
    for _ in 0..<4 where e.frame.midY > 700 { s.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)).press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))); sleep(1) }
    print("STATE tap \(name) \(e.frame)")
    let f = e.frame; s.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.minX + f.width * dx, dy: f.midY)).tap(); sleep(2) }
  func test() {
    s.activate(); sleep(3)
    if env["HOME_APP"] == "1" { home() }
    tapMid(s.webViews.buttons.matching(NSPredicate(format: "label CONTAINS 'MacBook'")).firstMatch, "mac"); sleep(3)
    if env["GESTURES"] == "1" { gestures(); return }
    if env["PROBE"] == "1" { for i in 0..<5 { tapMid(el("Open controls"), "controls"); let ok = el("Disconnect").exists; print("STATE try \(i) open=\(ok)"); if ok { s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap(); sleep(2) } }; return }
    for i in 0..<3 where !el("Disconnect").exists { if i > 0 { print("STATE RETRY controls") }; tapMid(el("Open controls"), "controls") }
    let row = el("Keyboard"); 
    guard row.waitForExistence(timeout: 5) else { print("STATE no Keyboard row"); shot("fail"); return }
    for _ in 0..<4 where row.frame.midY > 700 { s.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)).press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))); sleep(1) }
    print("STATE row \(row.frame)")
    // both designs have the control at the right end of the row
    s.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 362, dy: row.frame.midY)).tap()
    shot("screen-kb")
    if el("Disconnect").exists { print("STATE RETRY Keyboard row") // iOS eats a tap made while the sheet still glides
      s.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 362, dy: el("Keyboard").frame.midY)).tap(); shot("screen-kb") }
    if !s.keyboards.firstMatch.exists { tapMid(el("Show iPhone keyboard"), "kb icon"); shot("screen-typing") }
    tapMid(el("Open controls"), "controls"); tapMid(el("Terminal"), "terminal"); sleep(2)
    shot("term")
    tapMid(el("ctrl"), "ctrl key")
    s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap(); shot("term-kb")
    let esc = s.webViews.buttons["esc"].firstMatch // above the keyboard; s.keyboards does not see it from a Home Screen app
    XCTAssert(esc.exists && esc.frame.maxY < 600, "terminal key row is not above the iOS keyboard")
  }
  /// Real iOS touches on the stream; run.sh prints what the agent received.
  func gestures() {
    func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { s.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    func mark(_ n: String) { print("STATE GESTURE \(n) \(Date().timeIntervalSince1970)") }
    mark("tap"); at(0.4, 0.5).tap(); sleep(3)
    mark("tap again"); at(0.4, 0.5).tap(); sleep(3)
    mark("slow tap"); at(0.4, 0.5).press(forDuration: 0.2); sleep(3)
    mark("double tap"); at(0.4, 0.5).doubleTap(); sleep(3)
    mark("two taps 150ms"); at(0.4, 0.5).tap(); usleep(150_000); at(0.4, 0.5).tap(); sleep(3)
    mark("drag"); at(0.3, 0.5).press(forDuration: 0.05, thenDragTo: at(0.7, 0.5)); sleep(3)
    tapMid(el("Open controls"), "controls"); tapMid(el("Touch"), "touch mode"); at(0.5, 0.09).tap(); sleep(3); shot("touch"); if el("Disconnect").exists { print("STATE missing: sheet still open") }
    mark("touch tap"); at(0.4, 0.5).tap(); sleep(3)
    mark("touch drag"); at(0.3, 0.5).press(forDuration: 0.05, thenDragTo: at(0.7, 0.5)); sleep(3)
    mark("touch hold drag"); at(0.3, 0.5).press(forDuration: 0.8, thenDragTo: at(0.7, 0.5)); sleep(3)
  }
  func home() {
    let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    if env["LAUNCH_ONLY"] != "1" {
    s.buttons.matching(NSPredicate(format: "label IN {'More', 'MoreMenuButton', 'Page Menu'} OR identifier CONTAINS 'More'")).firstMatch.tap(); sleep(2)
    for l in ["Share", "View More", "Add to Home Screen"] {
      let e = s.descendants(matching: .any).matching(NSPredicate(format: "label == %@", l)).firstMatch
      if !e.waitForExistence(timeout: 4) { print("STATE home missing \(l)"); continue }
      if !e.isHittable { s.swipeUp() ; sleep(1) }
      e.tap(); sleep(2) }
    try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: env["OUT"]! + "-home.png"))
    let add = s.buttons["Add"].firstMatch
    if add.waitForExistence(timeout: 5) { add.tap() } else { print("STATE no Add; \(s.buttons.allElementsBoundByIndex.map{$0.label}.prefix(40))") }
    sleep(3) }
    else { XCUIDevice.shared.press(.home); sleep(2) }
    s = XCUIApplication(bundleIdentifier: "com.apple.webapp"); 
    _ = sb.icons["Mackl"].firstMatch.waitForExistence(timeout: 5); let all = sb.icons.matching(identifier: "Mackl").allElementsBoundByIndex; print("STATE icons \(all.count)"); let icon = all.last!
    print("STATE icon \(icon.waitForExistence(timeout: 5))"); icon.tap(); sleep(5)
  }
}

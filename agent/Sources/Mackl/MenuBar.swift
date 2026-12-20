import AppKit
import Foundation
import SwiftUI

struct MacklSettings: Codable, Equatable {
  var paused = false
  var hidden = false
  var checkUpdates = true
  var lastUpdateCheck: Date?

  init(
    paused: Bool = false, hidden: Bool = false, checkUpdates: Bool = true,
    lastUpdateCheck: Date? = nil
  ) {
    self.paused = paused
    self.hidden = hidden
    self.checkUpdates = checkUpdates
    self.lastUpdateCheck = lastUpdateCheck
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    paused = try values.decodeIfPresent(Bool.self, forKey: .paused) ?? false
    hidden = try values.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
    checkUpdates = try values.decodeIfPresent(Bool.self, forKey: .checkUpdates) ?? true
    lastUpdateCheck = try values.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)
  }
}

enum SettingsStore {
  static var file: URL { Token.home.appendingPathComponent("settings.json") }

  static func load() -> MacklSettings {
    guard let data = try? Data(contentsOf: file),
      let value = try? JSONDecoder().decode(MacklSettings.self, from: data)
    else { return MacklSettings() }
    return value
  }

  @discardableResult
  static func save(_ value: MacklSettings) -> MacklSettings {
    do {
      try FileManager.default.createDirectory(at: Token.home, withIntermediateDirectories: true)
      try JSONEncoder().encode(value).write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    } catch {}
    return value
  }

  static func update(_ change: (inout MacklSettings) -> Void) {
    var value = load()
    change(&value)
    save(value)
  }
}

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
  static let shared = MenuBarController()
  private var item: NSStatusItem?
  private var timer: Timer?
  private var dailyTimer: Timer?
  private lazy var model = SetupModel(token: (try? Token.load()) ?? "")
  private lazy var updateModel: UpdateModel = {
    let model = UpdateModel()
    model.onBadgeChange = { [weak self] in self?.refreshIcon() }
    return model
  }()
  private lazy var popover: NSPopover = {
    let popover = NSPopover()
    popover.behavior = .transient
    popover.contentViewController = NSHostingController(
      rootView: SetupView(model: model, updateModel: updateModel))
    popover.delegate = self
    return popover
  }()

  func start() {
    NSApp.setActivationPolicy(.accessory)
    if !SettingsStore.load().hidden { show() }
    updateModel.checkDailyUpdate()
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refreshIcon() }
    }
    dailyTimer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.updateModel.checkDailyUpdate() }
    }
  }

  func show() {
    SettingsStore.update { $0.hidden = false }
    model.showMenuBarIcon = true
    guard item == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.target = self
    item.button?.action = #selector(togglePanel)
    self.item = item
    refreshIcon()
  }

  func hideIcon() {
    SettingsStore.update { $0.hidden = true }
    model.showMenuBarIcon = false
    popover.performClose(nil)
    if let item { NSStatusBar.system.removeStatusItem(item) }
    item = nil
  }

  /// Shows the icon if hidden and opens the panel under it.
  func openPanel() {
    show()
    updateModel.clearBadge()
    guard let button = item?.button, !popover.isShown else { return }
    NSApp.activate(ignoringOtherApps: true)
    // SwiftUI reports its size only after the popover is placed; without this it lands off screen.
    if let view = popover.contentViewController?.view { popover.contentSize = view.fittingSize }
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }

  @objc private func togglePanel() {
    if popover.isShown { popover.performClose(nil) } else { openPanel() }
  }

  func popoverWillShow(_ notification: Notification) { model.start() }
  func popoverDidClose(_ notification: Notification) { model.stop() }

  func setPaused(_ paused: Bool) {
    SettingsStore.update { $0.paused = paused }
    DistributedNotificationCenter.default().postNotificationName(
      paused ? .macklPauseRequested : .macklResumeRequested, object: Token.home.path, userInfo: nil,
      deliverImmediately: true)
    refreshIcon()
  }

  func quit() {
    popover.performClose(nil)
    let alert = NSAlert()
    alert.messageText = "Quit Mackl?"
    alert.informativeText = "Mackl stays off until you open it or log in again."
    alert.addButton(withTitle: "Quit")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    Launchd.run("bootout")
  }

  static func readStatus() -> MacklStatus? {
    (try? Data(contentsOf: Token.home.appendingPathComponent("status.json")))
      .flatMap { try? JSONDecoder().decode(MacklStatus.self, from: $0) }
  }

  static func iconImage(paused: Bool, badged: Bool) -> NSImage? {
    let image = NSImage(
      systemSymbolName: paused ? "iphone.slash" : "iphone.radiowaves.left.and.right",
      accessibilityDescription: paused ? "Mackl, off" : "Mackl, on")
    guard badged, let image else {
      image?.isTemplate = true
      return image
    }
    let badgedImage = NSImage(size: image.size)
    badgedImage.lockFocus()
    image.draw(
      at: .zero, from: NSRect(origin: .zero, size: image.size), operation: .sourceOver, fraction: 1)
    NSColor.systemRed.setFill()
    NSBezierPath(
      ovalIn: NSRect(x: image.size.width - 5, y: image.size.height - 5, width: 5, height: 5)
    ).fill()
    badgedImage.unlockFocus()
    badgedImage.isTemplate = true
    return badgedImage
  }

  private func refreshIcon() {
    let paused = SettingsStore.load().paused
    let image = Self.iconImage(paused: paused, badged: updateModel.updateFound)
    item?.button?.image = image
  }
}

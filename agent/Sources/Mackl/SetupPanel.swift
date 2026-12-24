import AppKit
import SwiftUI

@MainActor
final class SetupModel: ObservableObject {
  @Published var tailscale: TailscaleState?
  @Published var setupError: String?
  @Published var approvalURL: URL?
  @Published var host: String?
  @Published var missing: Set<String>
  @Published var token: String
  @Published var paused: Bool
  @Published var phoneConnected = false
  @Published var showRotateConfirmation = false
  @Published var showMenuBarIcon: Bool
  @Published var screenGrantRequested = false
  private var timer: Timer?

  init(
    token: String, host: String? = nil, missing: Set<String> = [],
    settings: MacklSettings = SettingsStore.load()
  ) {
    self.token = token
    self.host = host
    self.missing = missing
    self.paused = settings.paused
    self.showMenuBarIcon = !settings.hidden
    self.tailscale = nil
  }

  func stop() {
    timer?.invalidate()
    timer = nil
  }

  func start() {
    refresh()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refresh() }
    }
  }

  func refresh() {
    let fake = ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1"
    if let token = try? Token.load() { self.token = token }
    paused = SettingsStore.load().paused
    phoneConnected = MenuBarController.readStatus()?.client != nil
    Task { [weak self] in
      let values = await Task.detached {
        (
          Tailscale.state(
            status: Tailscale.status(), serve: Tailscale.serveStatus(),
            executableExists: Tailscale.executable() != nil),
          Set(Permissions.missing(fake: fake))
        )
      }
      .value
      self?.tailscale =
        if let approval = self?.approvalURL, values.0 == .some(.needsServe) {
          .needsApproval(approval)
        } else { values.0 }
      self?.host = if case .ready(let host) = values.0 { host } else { nil }
      self?.missing = values.1
      if case .ready = values.0 { self?.setupError = nil }
    }
  }

  var link: String? { host.map { Token.pairingURL(host: $0, token: token) } }

  var statusText: String {
    if paused { return "Off · phones can't connect" }
    if !missing.isEmpty { return "Needs permission" }
    return phoneConnected ? "On · phone connected" : "On · waiting for your phone"
  }

  var tailscaleText: String {
    switch tailscale {
    case nil: return "Checking Tailscale…"
    case .missing: return "Tailscale is not installed"
    case .signedOut: return "Open Tailscale and sign in"
    case .needsServe: return "Set up Tailscale to pair a phone"
    case .needsApproval: return "Approve Tailscale in your browser"
    case .conflict(let target): return "Tailscale serve is used by \(target)"
    case .ready: return "Tailscale is ready"
    }
  }

  func setUpTailscale() {
    setupError = nil
    Task.detached { [weak self] in
      guard let self else { return }
      let result = performTailscaleSetup()
      await MainActor.run {
        self.approvalURL = result.approval
        self.setupError = result.error
        self.tailscale = result.state
        self.refresh()
      }
    }
  }

  static func runSetupForTest() -> (TailscaleState?, String?) {
    let result = performTailscaleSetup()
    return (result.state, result.error)
  }

  func setRemoteAccess(_ on: Bool) {
    paused = !on
    MenuBarController.shared.setPaused(!on)
  }

  func rotateToken() {
    guard let token = try? Token.rotate() else { return }
    self.token = token
    DistributedNotificationCenter.default().postNotificationName(
      .macklTokenDidRotate, object: Token.home.path, userInfo: nil, deliverImmediately: true)
  }

  func setMenuBarIcon(_ shown: Bool) {
    showMenuBarIcon = shown
    if shown { MenuBarController.shared.show() } else { MenuBarController.shared.hideIcon() }
  }

  func grantScreen() {
    screenGrantRequested = true
    Permissions.request()
    Permissions.open(pane: "Privacy_ScreenCapture")
  }

  func grantAccessibility() {
    Permissions.request()
    Permissions.open(pane: "Privacy_Accessibility")
  }

  func restart() { Launchd.run("kickstart", "-k") }
}

/// Talks to this agent's own launchd job. In a dev/test run (MACKL_HOME set) it just exits.
enum Launchd {
  static func run(_ arguments: String...) -> Never {
    if ProcessInfo.processInfo.environment["MACKL_HOME"] == nil {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
      process.arguments = arguments + ["gui/\(getuid())/com.palashlalwani.mackl"]
      try? process.run()
      process.waitUntilExit()
    }
    exit(0)
  }
}

struct SetupView: View {
  @ObservedObject var model: SetupModel
  @ObservedObject var updateModel: UpdateModel

  static func snapshot() -> SetupView {
    let model = SetupModel(
      token: String(repeating: "a", count: 64), host: "mac.example.ts.net",
      missing: ["accessibility"], settings: MacklSettings())
    let updateModel = UpdateModel(settings: MacklSettings())
    switch ProcessInfo.processInfo.environment["MACKL_SETUP_SNAPSHOT_STATE"] {
    case "missing":
      model.tailscale = .missing
      model.host = nil
    case "signedOut":
      model.tailscale = .signedOut
      model.host = nil
    case "needsServe":
      model.tailscale = .needsServe
      model.host = nil
    case "approval":
      model.tailscale = .needsApproval(URL(string: "https://login.tailscale.com/a/test")!)
      model.host = nil
    case "conflict":
      model.tailscale = .conflict("http://127.0.0.1:9999")
      model.host = nil
    case "error":
      model.tailscale = .needsServe
      model.host = nil
      model.setupError = String(repeating: "x", count: 300)
    default: model.tailscale = .ready("mac.example.ts.net")
    }
    switch ProcessInfo.processInfo.environment["MACKL_UPDATE_SNAPSHOT_STATE"] {
    case "checking": updateModel.updateState = .checking
    case "upToDate": updateModel.updateState = .upToDate
    case "available": updateModel.updateState = .available("0.1.1")
    case "downloading": updateModel.updateState = .downloading(40)
    case "installing": updateModel.updateState = .installing
    case "error": updateModel.updateError = "The update signature is invalid"
    default: break
    }
    return SetupView(model: model, updateModel: updateModel)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      pairing
      Divider()
      permissions
      Divider()
      footer
    }
    .frame(width: 300)
    .alert("Unpair all phones?", isPresented: $model.showRotateConfirmation) {
      Button("Unpair", role: .destructive) { model.rotateToken() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Every paired phone must scan the new code.")
    }
  }

  private var header: some View {
    HStack(alignment: .center) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Mackl").font(.system(size: 13, weight: .semibold))
        Text(model.statusText).font(.system(size: 11)).foregroundStyle(.secondary)
      }
      Spacer()
      Toggle(
        "Remote access",
        isOn: Binding(get: { !model.paused }, set: { model.setRemoteAccess($0) })
      )
      .toggleStyle(.switch).labelsHidden().controlSize(.small)
    }
    .padding(.horizontal, 14).padding(.vertical, 12)
  }

  @ViewBuilder private var pairing: some View {
    VStack(spacing: 10) {
      if let link = model.link, let image = QRCode.image(for: QRCode.content(link: link), size: 168)
      {
        Image(nsImage: image).interpolation(.none)
          .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
        Text("Scan with your phone's camera, then add it to the Home Screen.")
          .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        Button("Copy link") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(link, forType: .string)
        }
        .controlSize(.small)
      } else {
        VStack(spacing: 8) {
          Text(model.tailscaleText)
            .font(.system(size: 11)).foregroundStyle(.secondary)
          switch model.tailscale {
          case .needsServe:
            Button("Set up Tailscale", action: model.setUpTailscale).controlSize(.small)
          case .missing:
            Button("Get Tailscale") {
              NSWorkspace.shared.open(URL(string: "https://tailscale.com/download")!)
            }.controlSize(.small)
          case .signedOut:
            Button("Open Tailscale") {
              let ids = ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"]
              if let url = ids.compactMap({
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
              }).first {
                NSWorkspace.shared.open(url)
              } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
              }
            }.controlSize(.small)
          case .needsApproval(let url):
            Button("Approve in browser") {
              self.model.approvalURL = nil
              self.model.setupError = nil
              NSWorkspace.shared.open(url)
              self.model.refresh()
            }.controlSize(.small)
          case .conflict, .ready, nil: EmptyView()
          }
          if let error = model.setupError {
            Text(error).lineLimit(3).font(.system(size: 10)).foregroundStyle(.red)
          }
        }
        .multilineTextAlignment(.center)
      }
    }
    // Same height with or without the QR code, which loads after the panel opens: a popover that
    // grows while open keeps its bottom edge and pushes its top off the screen.
    .frame(maxWidth: .infinity).frame(height: 252).padding(.vertical, 14).padding(.horizontal, 14)
  }

  private var permissions: some View {
    VStack(alignment: .leading, spacing: 8) {
      PermissionRow(
        title: "Screen Recording", allowed: !model.missing.contains("screen"),
        action: model.screenGrantRequested
          ? ("Restart Mackl", model.restart) : ("Grant", model.grantScreen))
      PermissionRow(
        title: "Accessibility", allowed: !model.missing.contains("accessibility"),
        action: ("Grant", model.grantAccessibility))
      if Updater.isAdHoc {
        Text("Updates reset both. Grant them again after updating.")
          .font(.system(size: 10)).foregroundStyle(.tertiary)
      }
    }
    .padding(.horizontal, 14).padding(.vertical, 12)
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 2) {
      UpdateRow(model: updateModel)
      if Updater.isRelease {
        HStack {
          Text("Check for updates daily")
          Spacer()
          Toggle(
            "Check for updates daily",
            isOn: Binding(
              get: { updateModel.checkUpdates }, set: { updateModel.setCheckUpdates($0) })
          )
          .toggleStyle(.switch).labelsHidden().controlSize(.mini)
        }
        .padding(.vertical, 4)
      }
      HStack {
        Text("Show menu bar icon")
        Spacer()
        Toggle(
          "Show menu bar icon",
          isOn: Binding(get: { model.showMenuBarIcon }, set: { model.setMenuBarIcon($0) })
        )
        .toggleStyle(.switch).labelsHidden().controlSize(.mini)
      }
      .padding(.vertical, 4)
      MenuRow(title: "Unpair all phones…") { model.showRotateConfirmation = true }
      MenuRow(title: "Quit Mackl", shortcut: "⌘Q") { MenuBarController.shared.quit() }
        .keyboardShortcut("q")
    }
    .font(.system(size: 13))
    .padding(.horizontal, 14).padding(.vertical, 8)
  }
}

private struct TailscaleSetupResult: Sendable {
  let state: TailscaleState?
  let error: String?
  let approval: URL?
}

private func performTailscaleSetup() -> TailscaleSetupResult {
  let current = Tailscale.state(
    status: Tailscale.status(), serve: Tailscale.serveStatus(),
    executableExists: Tailscale.executable() != nil)
  guard current == .some(.needsServe) else {
    return TailscaleSetupResult(state: current, error: nil, approval: nil)
  }
  guard let executable = Tailscale.executable() else {
    return TailscaleSetupResult(state: .missing, error: nil, approval: nil)
  }
  let result = Shell.run(
    executable: executable, arguments: ["serve", "--bg", "47800"], timeout: 15)
  let text = String(decoding: result.output, as: UTF8.self)
  if let link = Tailscale.approvalLink(in: text) {
    return TailscaleSetupResult(state: .needsApproval(link), error: nil, approval: link)
  }
  if result.timedOut {
    return TailscaleSetupResult(state: current, error: "Tailscale setup timed out", approval: nil)
  }
  if result.status != 0 {
    return TailscaleSetupResult(
      state: current,
      error: text.split(separator: "\n").first.map(String.init) ?? "Tailscale setup failed",
      approval: nil)
  }
  let state = Tailscale.state(
    status: Tailscale.status(), serve: Tailscale.serveStatus(),
    executableExists: Tailscale.executable() != nil)
  return TailscaleSetupResult(state: state, error: nil, approval: nil)
}

private struct PermissionRow: View {
  let title: String
  let allowed: Bool
  let action: (String, () -> Void)

  var body: some View {
    HStack {
      Image(systemName: allowed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
        .foregroundStyle(allowed ? .green : .orange)
      Text(title).font(.system(size: 13))
      Spacer()
      if allowed {
        Text("Allowed").font(.system(size: 11)).foregroundStyle(.secondary)
      } else {
        Button(action.0, action: action.1).controlSize(.small)
      }
    }
  }
}

/// A menu-style row: plain text, highlighted on hover like an NSMenu item.
struct MenuRow: View {
  let title: String
  var shortcut: String?
  let action: () -> Void
  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      HStack {
        Text(title)
        Spacer()
        if let shortcut { Text(shortcut).font(.system(size: 12)).foregroundStyle(.tertiary) }
      }
      .padding(.vertical, 4).padding(.horizontal, 6)
      .contentShape(Rectangle())
      .background(
        hovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
    .buttonStyle(.plain)
    .padding(.horizontal, -6)
    .onHover { hovering = $0 }
  }
}

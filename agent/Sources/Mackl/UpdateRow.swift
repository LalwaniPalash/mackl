import AppKit
import SwiftUI

enum UpdateState: Equatable {
  case idle, checking, upToDate
  case available(String)
  case downloading(Int)
  case installing
}

@MainActor
final class UpdateModel: ObservableObject {
  @Published var updateState: UpdateState = .idle
  @Published var updateError: String?
  @Published var updateFound = false
  @Published var checkUpdates: Bool
  var onBadgeChange: (() -> Void)?

  init(settings: MacklSettings = SettingsStore.load()) { checkUpdates = settings.checkUpdates }
  func clearBadge() {
    updateFound = false
    onBadgeChange?()
  }
  func checkDailyUpdate() {
    guard Updater.isRelease,
      UpdateSchedule.shouldCheck(
        now: Date(), lastSuccessfulCheck: SettingsStore.load().lastUpdateCheck,
        enabled: checkUpdates)
    else { return }
    checkForUpdate(daily: true)
  }
  func checkForUpdate(daily: Bool = false) {
    guard Updater.isRelease, updateState == .idle || updateState == .upToDate else { return }
    updateState = .checking
    updateError = nil
    Task { @MainActor [weak self] in
      do {
        let manifest = try await Task.detached { try Updater.check() }.value
        guard let self else { return }
        SettingsStore.update { $0.lastUpdateCheck = Date() }
        if let manifest {
          self.updateState = .available(manifest.version)
          if daily {
            self.updateFound = true
            self.onBadgeChange?()
          }
        } else {
          self.updateState = .upToDate
        }
      } catch {
        // A signed answer this Mac cannot use (needs a newer macOS) is still a finished check.
        if case UpdateError.invalidManifest = error {
          SettingsStore.update { $0.lastUpdateCheck = Date() }
        }
        self?.updateError = error.localizedDescription
        self?.updateState = .idle
      }
    }
  }
  func installUpdate() {
    guard case .available = updateState else { return }
    updateState = .downloading(0)
    updateError = nil
    Task { @MainActor [weak self] in
      do {
        _ = try await Task.detached {
          try Updater.install { done, total in
            Task { @MainActor in
              self?.updateState =
                done >= total ? .installing : .downloading(Int(done * 100 / max(total, 1)))
            }
          }
        }.value
        Launchd.run("kickstart", "-k")
      } catch {
        self?.updateError = error.localizedDescription
        self?.updateState = .idle
      }
    }
  }
  func setCheckUpdates(_ enabled: Bool) {
    checkUpdates = enabled
    SettingsStore.update { $0.checkUpdates = enabled }
  }
}

/// One footer row. Errors replace the row's text, and the height is fixed, so the open popover never
/// changes size.
struct UpdateRow: View {
  @ObservedObject var model: UpdateModel

  var body: some View {
    Group {
      if !Updater.isRelease {
        status("Built from source")
      } else if let error = model.updateError {
        HStack(spacing: 8) {
          Text(error).font(.system(size: 11)).foregroundStyle(.red).lineLimit(2)
          Spacer(minLength: 0)
          if error == UpdateError.notWritable.localizedDescription {
            Button("Open") { NSWorkspace.shared.open(Updater.releasesPage) }
          } else {
            Button("Try again") { model.checkForUpdate() }
          }
        }
        .controlSize(.small)
      } else {
        switch model.updateState {
        case .idle:
          MenuRow(title: "Check for updates", shortcut: Updater.currentVersion) {
            model.checkForUpdate()
          }
        case .checking: status("Checking…")
        case .upToDate:
          MenuRow(title: "Up to date", shortcut: Updater.currentVersion) { model.checkForUpdate() }
        case .available(let version):
          MenuRow(title: "Update to \(version)", shortcut: Updater.currentVersion) {
            model.installUpdate()
          }
        case .downloading(let percent): status("Downloading… \(percent)%")
        case .installing: status("Installing…")
        }
      }
    }
    .frame(height: 30)
  }

  private func status(_ text: String) -> some View {
    HStack {
      Text(text).foregroundStyle(.secondary)
      Spacer()
    }
  }
}

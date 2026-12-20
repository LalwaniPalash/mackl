import Foundation

struct StatusClient: Codable, Sendable {
  let ua: String
  let since: Date
}

struct MacklStatus: Codable, Sendable {
  var version: String
  let pid: Int32
  var updatedAt: Date
  var state: String
  var client: StatusClient?
  var permissions: [String: Bool]
  var pairingURL: String?
  var preset: String
  var keepAwake: Bool
  var lastError: String?
  var paused: Bool
}

actor StatusFile {
  private let url: URL
  private var status: MacklStatus
  private var timer: Task<Void, Never>?

  init(
    version: String, preset: String, permissions: [String: Bool],
    paused: Bool = SettingsStore.load().paused
  ) {
    url = Token.home.appendingPathComponent("status.json")
    status = MacklStatus(
      version: version,
      pid: ProcessInfo.processInfo.processIdentifier,
      updatedAt: Date(),
      state: paused ? "off" : "idle",
      client: nil,
      permissions: permissions,
      pairingURL: nil,
      preset: preset,
      keepAwake: false,
      lastError: nil,
      paused: paused
    )
  }

  func start() {
    timer = Task { [weak self] in
      while !Task.isCancelled {
        await self?.write()
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  func update(
    state: String? = nil,
    client: StatusClient? = nil,
    permissions: [String: Bool]? = nil,
    preset: String? = nil,
    keepAwake: Bool? = nil,
    lastError: String? = nil,
    paused: Bool? = nil
  ) {
    if let state { status.state = state }
    if let client { status.client = client }
    if let permissions { status.permissions = permissions }
    if let preset { status.preset = preset }
    if let keepAwake { status.keepAwake = keepAwake }
    if let lastError { status.lastError = lastError }
    if let paused {
      status.paused = paused
      if paused {
        status.client = nil
        status.state = "off"
      } else if status.state == "off" {
        status.state = status.client == nil ? "idle" : "connected"
      }
    }
    write()
  }

  func write() {
    status.updatedAt = Date()
    status.pairingURL = Tailscale.host().map { "https://\($0)/" }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(status) else { return }
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    } catch {
      // Status is diagnostic; the server must continue if this path is unavailable.
    }
  }
}

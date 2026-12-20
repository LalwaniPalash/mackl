import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket
import Logging
import NIOWebSocket

final class Server: @unchecked Sendable {
  private let status: StatusFile
  private var peer: Peer?
  private var sessionID: UUID?
  private var sessionOutbound: WebSocketOutboundWriter?
  private var limiter = RateLimiter()
  private var input = Input()
  private var power = Power()
  private let clipboard = Clipboard()
  private var statusTask: Task<Void, Never>?
  private var inputQueue: AsyncStream<Data>.Continuation?
  private var terminalQueue: AsyncStream<Data>.Continuation?
  private var terminal: Terminal?
  private var terminalUsesTmux = false
  private var lastFrameCount = 0
  private let logger = Logger(label: "com.palashlalwani.mackl")
  private let push: PushManager
  private let identity: MacIdentity
  private var paused = SettingsStore.load().paused

  init(status: StatusFile) throws {
    self.status = status
    self.identity = try MacIdentity()
    self.push = try PushManager(
      macID: identity.id, macName: identity.name,
      logger: { message in
        Logger(label: "com.palashlalwani.mackl").error("\(message)")
      })
    DistributedNotificationCenter.default().addObserver(
      forName: .macklTokenDidRotate, object: Token.home.path, queue: nil
    ) { [weak self] _ in self?.invalidateSession() }
    DistributedNotificationCenter.default().addObserver(
      forName: .macklUnpairRequested, object: Token.home.path, queue: nil
    ) { [weak self] _ in
      _ = try? Token.rotate()
      self?.invalidateSession()
    }
    DistributedNotificationCenter.default().addObserver(
      forName: .macklPauseRequested, object: Token.home.path, queue: nil
    ) { [weak self] _ in self?.setPaused(true) }
    DistributedNotificationCenter.default().addObserver(
      forName: .macklResumeRequested, object: Token.home.path, queue: nil
    ) { [weak self] _ in self?.setPaused(false) }
  }

  func run() async throws {
    let root = webRoot()
    let router = Router(context: BasicWebSocketRequestContext.self)
    router.get("healthz") { request, _ in
      self.jsonResponse(
        status: .ok,
        object: [
          "ok": true, "version": "1", "protocol": 2, "id": self.identity.id,
          "name": self.identity.name, "alerts": self.push.alertsRejected ? "rejected" : NSNull(),
        ], request: request, cors: true)
    }
    router.get { request, _ in self.staticResponse(path: request.uri.path, root: root) }
    router.get("**") { request, _ in self.staticResponse(path: request.uri.path, root: root) }
    router.post("api/notify") { request, _ in await self.notify(request) }
    router.post("api/upload") { request, _ in await self.upload(request) }
    router.get("api/files") { request, _ in self.files(request) }
    router.get("api/file") { request, _ in self.file(request) }
    router.on("healthz", method: .options, use: { request, _ in self.corsResponse(request) })
    router.on("api/upload", method: .options, use: { request, _ in self.corsResponse(request) })
    router.on("api/files", method: .options, use: { request, _ in self.corsResponse(request) })
    router.on("api/file", method: .options, use: { request, _ in self.corsResponse(request) })
    router.ws("/ws") { [weak self] inbound, outbound, _ in
      guard let self else { return }
      await self.handle(inbound: inbound, outbound: outbound)
    }
    let port = Int(ProcessInfo.processInfo.environment["MACKL_PORT"] ?? "47800") ?? 47800
    let configuration = ApplicationConfiguration(address: .hostname("127.0.0.1", port: port))
    let application = Application(
      router: router, server: .http1WebSocketUpgrade(webSocketRouter: router),
      configuration: configuration)
    try await application.runService()
  }

  private func handle(inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter) async {
    let id = UUID()
    var authenticated = false
    do {
      for try await frame in inbound {
        if authenticated && sessionID != id { break }
        guard frame.opcode == .text else { continue }
        guard frame.data.readableBytes <= 64 * 1024 else { break }
        guard
          let text = frame.data.getString(
            at: frame.data.readerIndex, length: frame.data.readableBytes),
          let data = text.data(using: .utf8)
        else { continue }
        if !authenticated {
          guard let result = try await authenticate(data: data, sessionID: id, outbound: outbound)
          else { break }
          authenticated = result
          continue
        }
        await handleSignalling(data, outbound: outbound)
      }
    } catch {
      logger.error("websocket ended: \(String(describing: error))")
    }
    if authenticated { logger.notice("phone disconnected") }
    guard sessionID == id else { return }
    sessionID = nil
    closeSession()
    await status.update(state: paused ? "off" : "idle", client: nil, paused: paused)
  }

  private func authenticate(data: Data, sessionID id: UUID, outbound: WebSocketOutboundWriter)
    async throws -> Bool?
  {
    guard limiter.allowed else {
      try await send(type: "error", fields: ["code": "auth"], outbound: outbound)
      return nil
    }
    guard let hello = try? JSONDecoder().decode(Hello.self, from: data),
      Token.constantTimeEqual(hello.token, (try? Token.load()) ?? "")
    else {
      limiter.failed()
      try await send(type: "error", fields: ["code": "auth"], outbound: outbound)
      return nil
    }
    limiter.succeeded()
    guard !paused else {
      try await send(
        type: "error", fields: ["code": "paused", "message": "Mackl is off on this Mac"],
        outbound: outbound)
      return nil
    }
    sessionID = id
    sessionOutbound = outbound
    logger.notice("phone connected")
    push.resetBadge()
    let missing = Permissions.missing(fake: isFakeCapture)
    guard !Permissions.blocksSession(missing: missing) else {
      await status.update(
        state: "error", permissions: permissions(missing: missing), lastError: "Missing permission")
      try await send(
        type: "error", fields: ["code": "permission", "missing": missing], outbound: outbound)
      return nil
    }
    peer?.close()
    terminal?.close()
    terminal = nil
    // One consumer keeps input in arrival order (a Task per message can reorder down/up).
    let (inputs, queue) = AsyncStream<Data>.makeStream()
    inputQueue?.finish()
    inputQueue = queue
    let (terminalMessages, terminalQueue) = AsyncStream<Data>.makeStream()
    self.terminalQueue?.finish()
    self.terminalQueue = terminalQueue
    Task { [weak self] in
      for await data in inputs { await self?.handleInput(data, outbound: outbound) }
    }
    Task { [weak self] in
      for await data in terminalMessages { await self?.handleTerminal(data, outbound: outbound) }
    }
    peer = Peer(
      onSignal: { message in Task { try? await outbound.write(.text(message)) } },
      onInput: { data in queue.yield(data) },
      onInputOpen: { [weak self] in
        self?.peer?.sendStatus(Self.pushMessage(key: self?.push.vapidKey ?? ""))
      },
      onTerm: { data in terminalQueue.yield(data) })
    let client = StatusClient(ua: hello.client.ua, since: Date())
    await status.update(
      state: "connected", client: client, permissions: permissions(missing: missing))
    if !isFakeCapture { await Displays.wakeAndWait() }
    do { try await peer?.start() } catch {
      logger.error("capture failed: \(String(describing: error))")
      await status.update(state: "error", lastError: "Capture failed")
      try await send(type: "error", fields: ["code": "capture"], outbound: outbound)
      return nil
    }
    if let capture = peer?.capture {
      input.setDisplay(id: capture.displayID, bounds: capture.displayBounds)
      input.setSourceFrame(capture.sourceFrame)
    }
    try await sendWelcome(outbound: outbound)
    do { try await peer?.offer() } catch {
      logger.error("offer failed: \(String(describing: error))")
      return nil
    }
    startStatusUpdates()
    return true
  }

  private func invalidateSession() {
    sessionID = nil
    closeSession()
  }

  private func setPaused(_ value: Bool) {
    paused = value
    SettingsStore.update { $0.paused = value }
    if value, let outbound = sessionOutbound {
      // Tell the live phone, so it shows "off" and stops retrying instead of waiting for its next frame.
      Task {
        try? await self.send(
          type: "error", fields: ["code": "paused", "message": "Mackl is off on this Mac"],
          outbound: outbound)
      }
    }
    if value {
      sessionID = nil
      closeSession()
    }
    Task { await status.update(client: nil, paused: value) }
  }

  private func closeSession() {
    sessionOutbound = nil
    peer?.close()
    peer = nil
    terminal?.close()
    terminal = nil
    terminalQueue?.finish()
    terminalQueue = nil
    inputQueue?.finish()
    inputQueue = nil
    statusTask?.cancel()
    statusTask = nil
    input.releaseHeld()
    power.endSession()
  }

  private func handleTerminal(_ data: Data, outbound: WebSocketOutboundWriter) async {
    guard data.count <= 64 * 1024,
      let message = try? JSONDecoder().decode(TerminalMessage.self, from: data)
    else { return }
    switch message {
    case .open(let cols, let rows):
      input.logDecodedMessage(data)
      // A shell that exited ("Session ended, tap to restart") gets a fresh PTY; a live one re-attaches.
      if terminal?.isRunning != true {
        terminal?.close()
        terminal = Terminal()
        do {
          terminalUsesTmux =
            try terminal?.start(
              cols: cols, rows: rows,
              onOutput: { [weak self] data in self?.peer?.sendTerm(binary: data) ?? false },
              onExit: { [weak self] code in
                self?.peer?.sendTermText(Self.terminalMessage(type: "exit", fields: ["code": code]))
              },
              shouldResume: { [weak self] in (self?.peer?.termBufferedAmount ?? 0) < 1024 * 1024 })
            ?? false
        } catch {
          terminal = nil
          return
        }
      } else {
        terminal?.resize(cols: cols, rows: rows)
      }
      // `opened` goes on the term channel, where the phone listens for it (protocol.md, Terminal).
      peer?.sendTermText(
        Self.terminalMessage(type: "opened", fields: ["tmux": terminalUsesTmux]))
    case .input(let value): terminal?.write(Data(value.utf8))
    case .size(let cols, let rows):
      input.logDecodedMessage(data)
      terminal?.resize(cols: cols, rows: rows)
    }
  }

  private func handleSignalling(_ data: Data, outbound: WebSocketOutboundWriter) async {
    guard let message = try? JSONDecoder().decode(SignallingMessage.self, from: data) else {
      return
    }
    switch message.type {
    case "answer": if let sdp = message.sdp { peer?.answer(sdp) }
    case "ice":
      if let candidate = message.candidate, let mid = message.sdpMid,
        let index = message.sdpMLineIndex
      {
        peer?.addICE(candidate: candidate, mid: mid, index: index)
      }
    case "ping":
      if let value = message.t {
        try? await send(type: "pong", fields: ["t": value], outbound: outbound)
      }
    default: break
    }
  }

  private func handleInput(_ data: Data, outbound: WebSocketOutboundWriter) async {
    guard data.count <= 64 * 1024,
      let message = try? JSONDecoder().decode(InputMessage.self, from: data)
    else { return }
    if let capture = peer?.capture {
      input.setDisplay(id: capture.displayID, bounds: capture.displayBounds)
    }
    if case .push = message {
      // Push auth material must not be copied to the dry-run input log.
    } else {
      input.logDecodedMessage(data)
    }
    switch message {
    case .windows:
      peer?.sendStatus(Self.windowsMessage((try? await WindowSource.list()) ?? []))
    case .source(let windowID):
      await peer?.capture.setSource(windowID: windowID)
      input.setSourceFrame(peer?.capture.sourceFrame)
      await input.raiseSource(windowID)
      publishStatus()
    case .quality(let preset): peer?.setPreset(preset)
    case .clip(let text): clipboard.set(text)
    case .power(let action, let on, let sticky):
      if action == "keepAwake" { power.keepAwake(on ?? false, sticky: sticky ?? false) }
      if action == "displaySleep" { power.displaySleep() }
      if action == "lock", !power.lock() {
        try? await send(type: "error", fields: ["code": "permission"], outbound: outbound)
      }
    case .audio(let on): peer?.setSoundEnabled(on)
    case .push(let subscription): try? push.add(subscription)
    default:
      if !isFakeCapture { Displays.wakeIfDark() }
      if let error = input.handle(message) { logger.error("input rejected: \(error)") }
    }
    publishStatus()
  }

  private func startStatusUpdates() {
    statusTask?.cancel()
    statusTask = Task { [weak self] in
      self?.clipboard.resend()
      while !Task.isCancelled {
        if let capture = self?.peer?.capture {
          await capture.recoverFromDarkScreen()
          await capture.refreshSource()
          self?.input.setDisplay(id: capture.displayID, bounds: capture.displayBounds)
          self?.input.setSourceFrame(capture.sourceFrame)
        }
        self?.publishStatus()
        self?.publishClipboard()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  private func publishStatus() {
    guard let peer else { return }
    let battery = power.battery()
    let cursor = input.normalizedCursor
    let fps = max(0, (peer.capture.framesSent - lastFrameCount) / 2)
    lastFrameCount = peer.capture.framesSent
    var object: [String: Any] = [
      "t": "status", "battery": battery.level, "charging": battery.charging,
      "keepAwake": power.active, "cursor": ["x": cursor.x, "y": cursor.y],
      "fps": fps, "preset": peer.capture.preset, "headless": peer.capture.headless,
    ]
    object["source"] = peer.capture.sourceDescription ?? NSNull()
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    peer.sendStatus(data)
    Task { await status.update(preset: peer.capture.preset, keepAwake: power.active) }
  }

  private func publishClipboard() {
    guard let peer, let text = clipboard.takeChange(),
      let data = try? JSONSerialization.data(withJSONObject: ["t": "clip", "s": text])
    else { return }
    peer.sendStatus(data)
  }

  private func sendWelcome(outbound: WebSocketOutboundWriter) async throws {
    let screen = peer?.capture.screen ?? ScreenInfo(width: 1440, height: 900, scale: 2)
    let object: [String: Any] = [
      "type": "welcome", "mac": ["name": identity.name, "id": identity.id],
      "screen": ["w": screen.width, "h": screen.height, "scale": screen.scale],
      "headless": peer?.capture.headless ?? false, "version": "1", "protocol": 2,
      "alerts": push.alertsRejected ? "rejected" : NSNull(),
    ]
    let data = try JSONSerialization.data(withJSONObject: object)
    try await outbound.write(.text(String(decoding: data, as: UTF8.self)))
  }

  private func send(type: String, fields: [String: Any], outbound: WebSocketOutboundWriter)
    async throws
  {
    var object: [String: Any] = ["type": type]
    fields.forEach { key, value in object[key] = value }
    let data = try JSONSerialization.data(withJSONObject: object)
    try await outbound.write(.text(String(decoding: data, as: UTF8.self)))
  }

  private func staticResponse(path: String, root: URL) -> Response {
    guard let file = StaticFiles.path(for: path, root: root) else {
      return Response(status: .notFound, headers: [:], body: .init())
    }
    guard let data = try? Data(contentsOf: file) else {
      return Response(status: .notFound, headers: [:], body: .init())
    }
    var headers: HTTPFields = [.contentType: StaticFiles.contentType(file.pathExtension)]
    addSecurityHeaders(&headers)
    return Response(status: .ok, headers: headers, body: .init(byteBuffer: ByteBuffer(bytes: data)))
  }

  private func addSecurityHeaders(_ headers: inout HTTPFields) {
    headers[HTTPField.Name("Content-Security-Policy")!] =
      "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self' https://*.ts.net wss://*.ts.net http://127.0.0.1:* ws://127.0.0.1:*; worker-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
    headers[HTTPField.Name("X-Content-Type-Options")!] = "nosniff"
    headers[HTTPField.Name("Referrer-Policy")!] = "no-referrer"
  }

  private func notify(_ request: Request) async -> Response {
    guard isAuthorized(request) else {
      return jsonResponse(status: .unauthorized, object: ["error": "unauthorized"])
    }
    guard let body = try? await request.body.collect(upTo: 16 * 1024),
      let text = body.getString(at: body.readerIndex, length: body.readableBytes),
      let payload = try? JSONDecoder().decode(PushRequest.self, from: Data(text.utf8))
    else { return jsonResponse(status: .badRequest, object: ["error": "bad body"]) }
    do {
      let sent = try push.notify(title: payload.title, body: payload.body)
      logger.notice("notify sent to \(sent) phone(s)")
      return jsonResponse(status: .ok, object: ["sent": sent])
    } catch PushError.invalidBody {
      return jsonResponse(status: .badRequest, object: ["error": "bad body"])
    } catch PushError.rateLimited {
      return jsonResponse(status: .tooManyRequests, object: ["error": "rate limited"])
    } catch {
      return jsonResponse(status: .internalServerError, object: ["error": "push failed"])
    }
  }

  private func isAuthorized(_ request: Request) -> Bool {
    guard let authorization = request.headers[.authorization], authorization.hasPrefix("Bearer ")
    else { return false }
    return Token.constantTimeEqual(
      String(authorization.dropFirst("Bearer ".count)), (try? Token.load()) ?? "")
  }

  private func upload(_ request: Request) async -> Response {
    guard isAuthorized(request) else {
      return jsonResponse(
        status: .unauthorized, object: ["error": "unauthorized"], request: request, cors: true)
    }
    if paused { return pausedResponse(request) }
    let name = String(request.uri.queryParameters["name"] ?? "upload")
    let (status, object) = await Files.upload(name: name, body: request.body)
    return jsonResponse(status: status, object: object, request: request, cors: true)
  }

  private func files(_ request: Request) -> Response {
    guard isAuthorized(request) else {
      return jsonResponse(
        status: .unauthorized, object: ["error": "unauthorized"], request: request, cors: true)
    }
    if paused { return pausedResponse(request) }
    let values = Files.listing().map {
      ["dir": $0.directory.rawValue, "name": $0.name, "size": $0.size, "mtime": $0.mtime]
        as [String: Any]
    }
    return jsonResponse(status: .ok, object: ["files": values], request: request, cors: true)
  }

  private func file(_ request: Request) -> Response {
    guard isAuthorized(request) else {
      return jsonResponse(
        status: .unauthorized, object: ["error": "unauthorized"], request: request, cors: true)
    }
    if paused { return pausedResponse(request) }
    guard let directory = FileDirectory(rawValue: String(request.uri.queryParameters["dir"] ?? "")),
      let name = request.uri.queryParameters["name"].map(String.init),
      let url = Files.lookup(directory: directory, name: name),
      let response = Files.response(for: url)
    else {
      var headers: HTTPFields = [:]
      addCors(&headers, request: request)
      return Response(status: .notFound, headers: headers, body: .init())
    }
    var headers = response.headers
    addCors(&headers, request: request)
    headers[HTTPField.Name("Access-Control-Expose-Headers")!] = "Content-Disposition"
    return Response(status: response.status, headers: headers, body: response.body)
  }

  private func jsonResponse(
    status: HTTPResponse.Status, object: [String: Any], request: Request? = nil, cors: Bool = false
  ) -> Response {
    let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
    var headers: HTTPFields = [.contentType: "application/json"]
    if cors { addCors(&headers, request: request) }
    return Response(
      status: status, headers: headers,
      body: .init(byteBuffer: ByteBuffer(bytes: data)))
  }

  private func pausedResponse(_ request: Request) -> Response {
    jsonResponse(
      status: .forbidden,
      object: ["code": "paused", "message": "Mackl is off on this Mac"],
      request: request, cors: true)
  }

  private func addCors(_ headers: inout HTTPFields, request: Request?) {
    headers[HTTPField.Name("Vary")!] = "Origin"
    if let origin = request?.headers[HTTPField.Name("Origin")!], Cors.allowed(String(origin)) {
      headers[HTTPField.Name("Access-Control-Allow-Origin")!] = origin
    }
  }

  private func corsResponse(_ request: Request) -> Response {
    var headers: HTTPFields = [:]
    addCors(&headers, request: request)
    headers[HTTPField.Name("Access-Control-Allow-Methods")!] = "GET, POST"
    headers[HTTPField.Name("Access-Control-Allow-Headers")!] = "Authorization, Content-Type"
    return Response(status: .noContent, headers: headers, body: .init())
  }

  private static func pushMessage(key: String) -> Data {
    let data = try? JSONSerialization.data(withJSONObject: ["t": "vapid", "key": key])
    return data ?? Data()
  }

  private static func windowsMessage(_ list: [WindowInfo]) -> Data {
    let values = list.map {
      ["id": $0.id, "app": $0.app, "title": $0.title, "w": $0.width, "h": $0.height]
        as [String: Any]
    }
    return (try? JSONSerialization.data(withJSONObject: ["t": "windows", "list": values])) ?? Data()
  }

  private func webRoot() -> URL {
    let path =
      ProcessInfo.processInfo.environment["MACKL_WEB_DIR"]
      ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/web").path
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  private func permissions(missing: [String]) -> [String: Bool] {
    ["screen": !missing.contains("screen"), "accessibility": !missing.contains("accessibility")]
  }

  private var isFakeCapture: Bool {
    ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1"
  }

  private static func terminalMessage(type: String, fields: [String: Any]) -> String {
    var object: [String: Any] = ["type": type]
    fields.forEach { object[$0.key] = $0.value }
    let data = try? JSONSerialization.data(withJSONObject: object)
    return String(decoding: data ?? Data("{}".utf8), as: UTF8.self)
  }
}

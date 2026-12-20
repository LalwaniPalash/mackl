import AVFoundation
import AppKit
import CryptoKit
import Foundation
import Testing

@testable import Mackl

@Suite(.serialized)
struct MacklTests {
  @Test
  func m2LoginDecisionsAndPlist() throws {
    let app = URL(fileURLWithPath: "/Applications/Mackl.app")
    #expect(
      LoginItem.decision(environment: ["XPC_SERVICE_NAME": LoginItem.label], bundleURL: app)
        == .agent)
    #expect(LoginItem.decision(environment: ["MACKL_HOME": "/tmp/m"], bundleURL: app) == .agent)
    #expect(
      LoginItem.decision(environment: [:], bundleURL: URL(fileURLWithPath: "/tmp/Mackl.app"))
        == .wrongFolder)
    #expect(LoginItem.decision(environment: [:], bundleURL: app) == .register)
    let plist = LoginItem.plist(appURL: app, home: URL(fileURLWithPath: "/tmp/home"))
    #expect(plist["Label"] as? String == LoginItem.label)
    #expect(plist["Program"] as? String == "/Applications/Mackl.app/Contents/MacOS/Mackl")
    #expect(plist["RunAtLoad"] as? Bool == true)
    #expect(
      LoginItem.plistURL(home: URL(fileURLWithPath: "/tmp/home")).path.hasSuffix(
        "/com.palashlalwani.mackl.plist"))
    let xml = try LoginItem.plistXML(appURL: app, home: URL(fileURLWithPath: "/tmp/home"))
    #expect(String(decoding: xml, as: UTF8.self).contains("StandardErrorPath"))
  }

  @Test
  func m2TailscaleStatesAndApproval() {
    let running: [String: Any] = [
      "BackendState": "Running", "Self": ["DNSName": "mac.example.ts.net"],
    ]
    #expect(Tailscale.state(status: nil, serve: nil, executableExists: false) == .missing)
    #expect(Tailscale.state(status: ["BackendState": "Stopped"], serve: nil) == .signedOut)
    #expect(Tailscale.state(status: running, serve: nil) == nil)
    #expect(Tailscale.state(status: running, serve: [:]) == .needsServe)
    let ours: [String: Any] = [
      "Web": [
        "mac.example.ts.net:443": [
          "Handlers": [
            "/": ["Proxy": "http://127.0.0.1:47800"]
          ]
        ]
      ]
    ]
    #expect(Tailscale.state(status: running, serve: ours) == .ready("mac.example.ts.net"))
    let path: [String: Any] = [
      "Web": ["mac.example.ts.net:443": ["Handlers": ["/": ["Path": "/tmp/site"]]]]
    ]
    #expect(Tailscale.state(status: running, serve: path) == .conflict("/tmp/site"))
    let text: [String: Any] = [
      "Web": ["mac.example.ts.net:443": ["Handlers": ["/": ["Text": "hello"]]]]
    ]
    #expect(Tailscale.state(status: running, serve: text) == .conflict("hello"))
    let tcp: [String: Any] = ["TCP": ["443": ["TCPForward": "tcp://127.0.0.1:22"]]]
    #expect(Tailscale.state(status: running, serve: tcp) == .conflict("tcp://127.0.0.1:22"))
    let otherPath: [String: Any] = [
      "Web": ["mac.example.ts.net:443": ["Handlers": ["/health": ["Proxy": "x"]]]]
    ]
    #expect(Tailscale.state(status: running, serve: otherPath) == .needsServe)
    let both: [String: Any] = [
      "Web": [
        "z.ts.net:443": ["Handlers": ["/": ["Proxy": "http://127.0.0.1:9999"]]],
        "a.ts.net:443": ["Handlers": ["/": ["Proxy": "http://127.0.0.1:47800"]]],
      ]
    ]
    #expect(Tailscale.state(status: running, serve: both) == .conflict("http://127.0.0.1:9999"))
    let approval = Tailscale.approvalLink(
      in: "please visit https://login.tailscale.com/a/abc?next=1")
    #expect(approval?.absoluteString == "https://login.tailscale.com/a/abc?next=1")
  }

  @Test
  func m2NotificationMessagesStayBounded() throws {
    let message = NotificationCLI.message(
      arguments: ["Title", String(repeating: "x", count: 400)], input: nil)
    let data = try #require(NotificationCLI.limited(message))
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
    #expect(object["title"]?.count == 5)
    #expect(object["body"]?.count == 300)
    let hook = NotificationCLI.message(
      arguments: ["--hook"], input: Data(#"{"cwd":"/tmp/demo","message":"finished"}"#.utf8))
    #expect(hook.0 == "Claude Code")
    #expect(hook.1 == "finished")
    let brokenHook = NotificationCLI.message(arguments: ["--hook"], input: Data("{".utf8))
    #expect(brokenHook.0 == "Claude Code")
    #expect(brokenHook.1 == "Done in Claude Code")
  }

  @Test
  func m2LaunchctlRunnerAppendsJobAndRecordsOrder() throws {
    let calls = CallBox()
    let runner = LaunchctlRunner(
      run: { args in
        calls.values.append(args)
        return ""
      }, uid: "42")
    _ = try runner.job("print")
    _ = try runner.job("kickstart", "-k")
    #expect(
      calls.values == [
        ["print", "gui/42/\(LoginItem.label)"], ["kickstart", "-k", "gui/42/\(LoginItem.label)"],
      ])
  }

  @Test
  func setupRuleAndQRCodeRoundTrip() throws {
    #expect(shouldShowSetup(missing: ["screen"]))
    #expect(!shouldShowSetup(missing: []))
    let link = "https://mac.example/#t=a+b/c?~"
    let value = QRCode.content(link: link)
    #expect(
      value
        == "https://mackl.palashlalwani.com/#add=https%3A%2F%2Fmac.example%2F%23t%3Da%2Bb%2Fc%3F~")
    let image = try #require(QRCode.image(for: value, size: 240))
    let tiff = try #require(image.tiffRepresentation)
    let ci = try #require(CIImage(data: tiff))
    let detector = try #require(
      CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil))
    let feature = try #require(detector.features(in: ci).first as? CIQRCodeFeature)
    #expect(feature.messageString == value)
    let terminal = QRCode.terminal(link: link)
    let visible = terminal.split(separator: "\n").map {
      $0.replacingOccurrences(of: #"\u001B\[[0-9;]*m"#, with: "", options: .regularExpression)
    }
    #expect((visible.map(\.count).max() ?? 0) <= 2 * (33 + 8))
  }

  @Test
  func tokenComparisonAndKeyTable() {
    #expect(Token.constantTimeEqual("abc", "abc"))
    #expect(!Token.constantTimeEqual("abc", "abd"))
    #expect(KeyCode.table["KeyA"] == 0)
    #expect(KeyCode.table["Enter"] == 36)
    #expect(KeyCode.table["ArrowLeft"] == 123)
    #expect(KeyCode.table["Digit1"] == 18)
    #expect(KeyCode.table["Space"] == 49)
    #expect(KeyCode.table["Backspace"] == 51)
    #expect(KeyCode.table["Escape"] == 53)
    #expect(KeyCode.table["Tab"] == 48)
    #expect(KeyCode.table["F1"] == 122)
    #expect(KeyCode.table["F2"] == 120)
    #expect(KeyCode.table["F3"] == 99)
    #expect(KeyCode.table["F4"] == 118)
    #expect(KeyCode.table["F5"] == 96)
    #expect(KeyCode.table["F6"] == 97)
    #expect(KeyCode.table["F7"] == 98)
    #expect(KeyCode.table["F8"] == 100)
    #expect(KeyCode.table["F9"] == 101)
    #expect(KeyCode.table["F10"] == 109)
    #expect(KeyCode.table["F11"] == 103)
    #expect(KeyCode.table["F12"] == 111)
  }

  @Test
  func tokenFileIsCreatedWithPrivateMode() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    setenv("MACKL_HOME", directory.path, 1)
    defer {
      unsetenv("MACKL_HOME")
      try? FileManager.default.removeItem(at: directory)
    }
    let value = try Token.load()
    let attributes = try FileManager.default.attributesOfItem(atPath: Token.file.path)
    #expect(value.count == 64)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
  }

  @Test
  func settingsRoundTripAndPrivateMode() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    setenv("MACKL_HOME", directory.path, 1)
    defer {
      unsetenv("MACKL_HOME")
      try? FileManager.default.removeItem(at: directory)
    }
    SettingsStore.save(MacklSettings(paused: true, hidden: true))
    #expect(SettingsStore.load() == MacklSettings(paused: true, hidden: true))
    let attributes = try FileManager.default.attributesOfItem(atPath: SettingsStore.file.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
  }

  @Test
  func rfc8291Section5Vector() throws {
    let server = try P256.KeyAgreement.PrivateKey(
      rawRepresentation: try #require(base64url("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")))
    let receiver = try P256.KeyAgreement.PublicKey(
      x963Representation: try #require(
        base64url(
          "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4")
      ))
    let receiverData = receiver.x963Representation
    let salt = try #require(base64url("DGv6ra1nlYgDCS1FRnbzlw"))
    let auth = try #require(base64url("BTBZMqHH6r4Tts7J_aSIgg"))
    let record = try PushManager.encrypt(
      payload: Data("When I grow up, I want to be a watermelon".utf8),
      clientKey: receiver, clientKeyData: receiverData, auth: auth, salt: salt, ephemeral: server)
    let actual = record.base64URLEncodedForTest()
    #expect(
      actual
        == "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN",
    )
  }

  @Test
  func pushSubscriptionValidationRejectsWrongHost() {
    let keys = PushSubscription.Keys(
      p256dh: String(repeating: "A", count: 88), auth: String(repeating: "A", count: 22))
    #expect(!PushManager.valid(PushSubscription(endpoint: "https://example.com/push", keys: keys)))
    #expect(
      !PushManager.valid(PushSubscription(endpoint: "http://api.push.apple.com/push", keys: keys)))
  }

  @Test
  func corsAllowsConfiguredOriginOnly() {
    #expect(
      Cors.allowed(
        "https://mackl.palashlalwani.com",
        origins: "https://mackl.palashlalwani.com,http://localhost"))
    #expect(!Cors.allowed("https://evil.example", origins: "https://mackl.palashlalwani.com"))
  }

  @Test
  func vapidPairValidationAndSigningKey() throws {
    let client = P256.KeyAgreement.PrivateKey()
    let clientData = client.publicKey.x963Representation.base64URLEncodedForTest()
    let auth = Data(repeating: 1, count: 16).base64URLEncodedForTest()
    let key = P256.Signing.PrivateKey()
    let otherKey = P256.Signing.PrivateKey()
    let pair = VapidPair(
      pub: key.publicKey.x963Representation.base64URLEncodedForTest(),
      priv: key.rawRepresentation.base64URLEncodedForTest())
    let mismatched = VapidPair(
      pub: otherKey.publicKey.x963Representation.base64URLEncodedForTest(), priv: pair.priv)
    let subscription = PushSubscription(
      endpoint: "https://api.push.apple.com/3", keys: .init(p256dh: clientData, auth: auth),
      vapid: pair)
    #expect(PushManager.valid(subscription))
    #expect(
      !PushManager.valid(
        .init(endpoint: subscription.endpoint, keys: subscription.keys, vapid: mismatched)))
    #expect(
      !PushManager.valid(
        .init(
          endpoint: subscription.endpoint, keys: subscription.keys,
          vapid: .init(pub: pair.pub, priv: String(repeating: "x", count: 10)))))
    let request = try PushManager.request(for: subscription, payload: Data("{}".utf8), key: key)
    #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("k=\(pair.pub)") == true)
  }

  @Test
  func vapidJWTVerifiesWithPublicKey() throws {
    let key = P256.Signing.PrivateKey()
    let jwt = try PushManager.vapidJWT(key: key, endpoint: URL(string: "https://example.com/push")!)
    let parts = jwt.split(separator: ".")
    #expect(parts.count == 3)
    let message = Data("\(parts[0]).\(parts[1])".utf8)
    let signature = try #require(base64url(String(parts[2])))
    let jose = try P256.Signing.ECDSASignature(rawRepresentation: signature)
    #expect(key.publicKey.isValidSignature(jose, for: message))
  }

  @Test
  func rateLimiterUsesInjectedClock() {
    let clock = TestClock()
    var limiter = RateLimiter(now: { clock.date })
    for _ in 0..<4 {
      #expect(limiter.allowed)
      limiter.failed()
    }
    #expect(limiter.allowed)
    limiter.failed()
    #expect(!limiter.allowed)
    clock.date = clock.date.addingTimeInterval(60)
    #expect(limiter.allowed)
  }

  @Test
  func decodesEveryProtocolMessage() throws {
    let decoder = JSONDecoder()
    let messages = [
      "{\"t\":\"move\",\"x\":0.5,\"y\":0.5}",
      "{\"t\":\"moveBy\",\"dx\":1,\"dy\":-1}",
      "{\"t\":\"down\",\"b\":0}",
      "{\"t\":\"up\",\"b\":0}",
      "{\"t\":\"click\",\"b\":0,\"n\":2}",
      "{\"t\":\"scroll\",\"dx\":0,\"dy\":-1}",
      "{\"t\":\"key\",\"code\":\"KeyA\",\"down\":true,\"mods\":[]}",
      "{\"t\":\"text\",\"s\":\"hi\"}",
      "{\"t\":\"zoom\",\"scale\":1.1}",
      "{\"t\":\"quality\",\"preset\":\"auto\"}",
      "{\"t\":\"power\",\"a\":\"lock\"}",
      "{\"t\":\"audio\",\"on\":true}",
    ]
    for value in messages { _ = try decoder.decode(InputMessage.self, from: Data(value.utf8)) }
  }

  @Test
  func audioEncoderProducesSinePacketsAndResetsSequence() {
    let encoder = AudioEncoder()
    let packets = PacketBox()
    encoder.onPacket = { packets.values.append(($0, $1)) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    encoder.start()
    for chunk in 0..<47 {
      let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
      pcm.frameLength = 1024
      for channel in 0..<2 {
        for frame in 0..<1024 {
          let sample = chunk * 1024 + frame
          pcm.floatChannelData![channel][frame] =
            sin(Float(sample) * 2 * .pi * 440 / 48_000) * 0.3
        }
      }
      encoder.encode(pcm)
    }
    #expect((49...51).contains(packets.values.count))
    #expect(packets.values[0].0 == 0)
    #expect(!packets.values[0].1.isEmpty)

    var opusDescription = AudioStreamBasicDescription(
      mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
      mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
      mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
    let opus = AVAudioFormat(streamDescription: &opusDescription)!
    let pcmOutput = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    let decoder = AVAudioConverter(from: opus, to: pcmOutput)!
    var decoded: [Float] = []
    for (_, packet) in packets.values {
      let compressed = AVAudioCompressedBuffer(
        format: opus, packetCapacity: 1, maximumPacketSize: packet.count)
      packet.withUnsafeBytes { memcpy(compressed.data, $0.baseAddress!, packet.count) }
      compressed.byteLength = UInt32(packet.count)
      compressed.packetCount = 1
      compressed.packetDescriptions?[0] = AudioStreamPacketDescription(
        mStartOffset: 0, mVariableFramesInPacket: 960, mDataByteSize: UInt32(packet.count))
      let output = AVAudioPCMBuffer(pcmFormat: pcmOutput, frameCapacity: 2048)!
      var error: NSError?
      var supplied = false
      _ = decoder.convert(to: output, error: &error) { _, status in
        guard !supplied else {
          status.pointee = .noDataNow
          return nil
        }
        supplied = true
        status.pointee = AVAudioConverterInputStatus.haveData
        return compressed
      }
      decoded.append(
        contentsOf: UnsafeBufferPointer(
          start: output.floatChannelData![0], count: Int(output.frameLength)))
      #expect(error == nil)
    }
    #expect(abs(decoded.count - 48_000) <= 2_000)
    var crossings = 0
    for index in 1..<decoded.count where decoded[index - 1] <= 0 && decoded[index] > 0 {
      crossings += 1
    }
    #expect(abs(Double(crossings) - 440) <= 10)

    let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
    pcm.frameLength = 960
    encoder.stop()
    encoder.encode(pcm)
    #expect(packets.values.count == 50)
    encoder.start()
    encoder.encode(pcm)
    #expect(packets.values.last?.0 == 0)
    #expect(
      AudioFrame.make(sequence: 0x1234_5678, packet: Data([9]))
        == Data([0x12, 0x34, 0x56, 0x78, 9]))
  }

  @Test
  func rejectsMalformedMessages() {
    let decoder = JSONDecoder()
    let malformed = [
      "{\"t\":\"move\",\"x\":\"nan\",\"y\":0}",
      "{\"t\":\"move\",\"x\":null,\"y\":0}",
      "{\"t\":\"wat\"}",
      "{\"t\":\"down\",\"b\":3}",
      "{\"t\":\"text\",\"s\":\"\(String(repeating: "x", count: 4097))\"}",
    ]
    for value in malformed {
      #expect(throws: DecodingError.self) {
        try decoder.decode(InputMessage.self, from: Data(value.utf8))
      }
    }
  }

  @Test
  func coordinatesClamp() {
    #expect(
      Coordinates.point(x: 2, y: -1, size: .init(width: 100, height: 50)) == .init(x: 100, y: 0))
    #expect(
      Coordinates.clamp(.init(x: -1, y: 99), size: .init(width: 100, height: 50))
        == .init(x: 0, y: 50))
  }

  @Test
  func displayPickPrefersActiveMain() {
    #expect(Displays.pick(main: 1, active: [1, 8]) == 1)
    #expect(Displays.pick(main: 1, active: [8]) == 8)
    #expect(Displays.pick(main: 1, active: []) == nil)
  }

  @Test
  func coordinatesIncludeDisplayBoundsOrigin() {
    #expect(
      Coordinates.displayPoint(
        x: 0.5, y: 0.5, bounds: CGRect(x: -1440, y: 80, width: 1440, height: 900))
        == CGPoint(x: -720, y: 530))
  }

  @Test
  func windowRelativeCoordinatesMapToDisplay() {
    #expect(
      Coordinates.windowPoint(
        x: 0.5, y: 0.5,
        frame: CGRect(x: 700, y: 300, width: 400, height: 300),
        display: CGRect(x: 0, y: 0, width: 1440, height: 900))
        == CGPoint(x: 900, y: 450))
    #expect(WindowSource.fakeWindows.map(\.title) == ["Left", "Right"])
  }

  @Test
  func chosenWindowFollowsMovesResizesAndClose() {
    let right = WindowSource.fakeWindows[1]
    let moved = WindowInfo(
      id: 2, app: "FakeApp", title: "Right", frame: CGRect(x: 10, y: 20, width: 400, height: 300))
    let resized = WindowInfo(
      id: 2, app: "FakeApp", title: "Right", frame: CGRect(x: 700, y: 300, width: 500, height: 300))
    #expect(WindowSource.update(current: right, in: WindowSource.fakeWindows) == .keep)
    #expect(WindowSource.update(current: right, in: [moved]) == .moved(moved))
    #expect(WindowSource.update(current: right, in: [resized]) == .resized)
    #expect(WindowSource.update(current: right, in: [WindowSource.fakeWindows[0]]) == .gone)
  }

  @Test
  func moveByStaysInsideChosenWindow() {
    let frame = WindowSource.fakeWindows[1].frame
    #expect(Coordinates.clamp(CGPoint(x: frame.maxX + 50, y: frame.midY), frame: frame).x == 1100)
  }

  @Test
  func raiseMatchesFramesWithRounding() {
    let frame = CGRect(x: 700, y: 100, width: 400, height: 300)
    #expect(WindowSource.framesMatch(frame, CGRect(x: 700.5, y: 99.5, width: 400, height: 300.5)))
    #expect(!WindowSource.framesMatch(frame, CGRect(x: 0, y: 100, width: 400, height: 300)))
  }

  @Test
  func functionKeysAreRecognised() {
    #expect(KeyCode.isFunctionKey("F11"))
    #expect(KeyCode.isFunctionKey("F1"))
    #expect(!KeyCode.isFunctionKey("Find"))
    #expect(!KeyCode.isFunctionKey("KeyF"))
  }

  @Test
  func newSubscriptionReplacesSamePhone() {
    let keys = PushSubscription.Keys(p256dh: "p", auth: "a")
    let phone = VapidPair(pub: "phone", priv: "x")
    let old = PushSubscription(endpoint: "https://web.push.apple.com/old", keys: keys, vapid: phone)
    let other = PushSubscription(
      endpoint: "https://web.push.apple.com/other", keys: keys, vapid: nil)
    let new = PushSubscription(endpoint: "https://web.push.apple.com/new", keys: keys, vapid: phone)
    #expect(
      PushManager.adding(new, to: [old, other]).map(\.endpoint) == [new.endpoint, other.endpoint])
    let many = (0..<7).map { PushSubscription(endpoint: "https://e/\($0)", keys: keys, vapid: nil) }
    #expect(PushManager.adding(new, to: many).count == 5)
  }

  @Test
  func testAgentsUseTheirOwnTmuxSocket() {
    #expect(Terminal.tmuxSessionArgs(testHome: nil) == ["new-session", "-A", "-s", "mackl"])
    #expect(
      Terminal.tmuxSessionArgs(testHome: "/tmp/h")
        == ["-S", "/tmp/h/tmux.sock", "new-session", "-A", "-s", "mackl"])
  }

  @Test
  func staticPathTraversalRejected() {
    let root = URL(fileURLWithPath: "/tmp/web")
    #expect(StaticFiles.path(for: "/../x", root: root) == nil)
    #expect(StaticFiles.path(for: "/%2e%2e/x", root: root) == nil)
    #expect(StaticFiles.path(for: "/a/../../x", root: root) == nil)
    #expect(StaticFiles.path(for: "/index.html", root: root) != nil)
  }

  @Test
  func fileNamesAndLookupAreSafe() throws {
    #expect(Files.sanitize("../../x") == "x")
    #expect(Files.sanitize(".hidden") == "upload")
    #expect(Files.sanitize("a/b") == "b")
    #expect(Files.sanitize(String(repeating: "é", count: 200)).utf8.count <= 200)
    #expect(Files.sanitize(String(repeating: "x", count: 300)).utf8.count == 200)
    let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
      UUID().uuidString)
    setenv("MACKL_HOME", directory.path, 1)
    defer {
      unsetenv("MACKL_HOME")
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(
      at: Files.root(for: .downloads), withIntermediateDirectories: true)
    try Data([1]).write(to: Files.root(for: .downloads).appendingPathComponent("a.txt"))
    #expect(Files.uniqueName("a.txt", in: .downloads) == "a (1).txt")
    #expect(Files.lookup(directory: .downloads, name: "../token") == nil)
  }

  @Test
  func iceArrivingBeforeDescriptionIsQueued() {
    var queue = ICEQueue()
    let candidate = QueuedICE(candidate: "candidate", mid: "0", index: 0)
    #expect(queue.add(candidate).isEmpty)
    #expect(queue.descriptionSet() == [candidate])
    #expect(queue.add(candidate) == [candidate])
  }

  @Test
  func terminalMessagesValidateProtocol() throws {
    #expect(
      try JSONDecoder().decode(
        TerminalMessage.self, from: Data(#"{"t":"open","cols":80,"rows":24}"#.utf8))
        == .open(cols: 80, rows: 24))
    #expect(
      try JSONDecoder().decode(TerminalMessage.self, from: Data(#"{"t":"in","s":"ls\r"}"#.utf8))
        == .input("ls\r"))
    #expect(
      try JSONDecoder().decode(
        TerminalMessage.self, from: Data(#"{"t":"size","cols":100,"rows":30}"#.utf8))
        == .size(cols: 100, rows: 30))
    for value in [
      #"{"t":"wat"}"#, #"{"t":"size","cols":0,"rows":30}"#, #"{"t":"size","cols":80,"rows":9999}"#,
      #"{"t":"size","cols":1.5,"rows":30}"#,
    ] {
      #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(TerminalMessage.self, from: Data(value.utf8))
      }
    }
    let long = String(repeating: "x", count: 64 * 1024 + 1)
    let oversized = #"{"t":"in","s":""}"#.replacingOccurrences(of: "\"\"}", with: "\"\(long)\"}")
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(TerminalMessage.self, from: Data(oversized.utf8))
    }
  }

  @Test
  func terminalEnvironmentDoesNotLeak() {
    let environment = TerminalEnvironment.environment(
      home: "/tmp/home", user: "mackl", shell: "/bin/sh")
    #expect(environment["TERM"] == "xterm-256color")
    #expect(environment["PATH"] != nil)
    #expect(environment["HOME"] == "/tmp/home")
    #expect(environment["SECRET"] == nil)
  }

  @Test
  func terminalShellRunsAndExitsOnce() async throws {
    setenv("MACKL_TERM_SHELL", "/bin/sh", 1)
    defer { unsetenv("MACKL_TERM_SHELL") }
    let terminal = Terminal()
    let output = OutputBox()
    let exited = Expectation()
    _ = try terminal.start(
      cols: 80, rows: 24,
      onOutput: { data in
        output.append(data)
        return false
      },
      onExit: { code in
        output.exit(code)
        exited.signal()
      })
    terminal.write(Data("echo mackl-ok\nexit 3\n".utf8))
    try await exited.wait(timeout: .seconds(3))
    #expect(output.text.contains("mackl-ok"))
    #expect(output.exitCode == 3)
    terminal.close()
  }

  @Test
  func terminalChildDoesNotInheritAgentDescriptors() async throws {
    // A leaked listening socket kept port 47800 bound inside tmux after the agent exited (2026-12-18).
    setenv("MACKL_TERM_SHELL", "/bin/sh", 1)
    defer { unsetenv("MACKL_TERM_SHELL") }
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer { fds.forEach { Darwin.close($0) } }
    let terminal = Terminal()
    let output = OutputBox()
    let exited = Expectation()
    _ = try terminal.start(
      cols: 80, rows: 24,
      onOutput: { data in
        output.append(data)
        return false
      },
      onExit: { code in
        output.exit(code)
        exited.signal()
      })
    let probe = fds[1]
    terminal.write(
      Data(
        "if [ -e /dev/fd/\(probe) ]; then echo fd-leak-$((\(probe)+1000)); else echo fd-clean-$((\(probe)+1000)); fi\nexit 0\n"
          .utf8))
    try await exited.wait(timeout: .seconds(3))
    #expect(output.text.contains("fd-clean-\(probe + 1000)"), "\(output.text)")
    terminal.close()
  }

  @Test
  func terminalCtrlCReachesChildEvenWhenAgentIgnoresSIGINT() async throws {
    setenv("MACKL_TERM_SHELL", "/bin/sh", 1)
    let previous = signal(SIGINT, SIG_IGN)
    defer {
      unsetenv("MACKL_TERM_SHELL")
      signal(SIGINT, previous)
    }
    let terminal = Terminal()
    let output = OutputBox()
    let exited = Expectation()
    _ = try terminal.start(
      cols: 80, rows: 24,
      onOutput: { data in
        output.append(data)
        return false
      },
      onExit: { code in
        output.exit(code)
        exited.signal()
      })
    terminal.write(Data("sleep 30\n".utf8))
    try await Task.sleep(for: .milliseconds(300))
    terminal.write(Data([0x03]))
    terminal.write(Data("echo after-$((2+3))\nexit 0\n".utf8))
    try await exited.wait(timeout: .seconds(3))
    #expect(output.text.contains("after-5"))
    terminal.close()
  }

  @Test
  func terminalClosesCleanlyWhilePausedForBackpressure() async throws {
    setenv("MACKL_TERM_SHELL", "/bin/sh", 1)
    defer { unsetenv("MACKL_TERM_SHELL") }
    let terminal = Terminal()
    let output = OutputBox()
    _ = try terminal.start(
      cols: 80, rows: 24,
      onOutput: { data in
        output.append(data)
        return true
      },
      onExit: { _ in },
      shouldResume: { false })
    terminal.write(Data("yes\n".utf8))
    try await Task.sleep(for: .milliseconds(300))
    terminal.close()
    terminal.close()
    try await Task.sleep(for: .milliseconds(200))
    #expect(!terminal.isRunning)
  }

  @Test
  func terminalResizeReachesShell() async throws {
    setenv("MACKL_TERM_SHELL", "/bin/sh", 1)
    defer { unsetenv("MACKL_TERM_SHELL") }
    let terminal = Terminal()
    let output = OutputBox()
    let exited = Expectation()
    _ = try terminal.start(
      cols: 80, rows: 24,
      onOutput: { data in
        output.append(data)
        return false
      },
      onExit: { code in
        output.exit(code)
        exited.signal()
      })
    terminal.resize(cols: 100, rows: 30)
    terminal.write(Data("stty size\nexit 0\n".utf8))
    try await exited.wait(timeout: .seconds(3))
    #expect(output.text.contains("30 100"))
    terminal.close()
  }
  @Test
  func clipboardSkipsEchoAndSecrets() {
    let clip = Clipboard(dryRun: true)
    _ = clip.takeChange()
    clip.set("from phone")
    #expect(clip.takeChange() == nil)  // no echo back to the phone
    let board = NSPasteboard(name: .init("com.palashlalwani.mackl.test"))
    board.clearContents()
    board.setString("from mac", forType: .string)
    #expect(clip.takeChange() == "from mac")
    #expect(clip.takeChange() == nil)
    board.clearContents()
    board.setString("hunter2", forType: .string)
    board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
    #expect(clip.takeChange() == nil)  // password managers never leave the Mac
    clip.resend()
    #expect(clip.takeChange() == nil)  // still concealed after resend
  }

  @Test
  func updateVersionManifestAndScheduleRules() throws {
    #expect(UpdateVersion.compare("0.1.10", "0.1.9") == .orderedDescending)
    #expect(UpdateVersion.valid("1.2.3"))
    for bad in ["1.2", "1.2.3\n", "1..3", "", "1.2.3.4", "1.2.-3", "1.2.٣", "1.2.9999999999"] {
      #expect(!UpdateVersion.valid(bad))
    }
    let base =
      #"{"version":"0.1.1","zip":"Mackl-0.1.1.zip","sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","size":1,"minimumSystemVersion":"15.0.0"}"#
    let manifest = try Updater.validateManifest(
      Data(base.utf8), runningVersion: "0.1.0", systemVersion: "15.0.0")
    #expect(manifest.version == "0.1.1")
    for bad in [
      base.replacingOccurrences(of: "0.1.1", with: "0.1"),
      base.replacingOccurrences(of: "Mackl-0.1.1.zip", with: "other.zip"),
      base.replacingOccurrences(
        of: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", with: "bad"),
      base.replacingOccurrences(of: "\"size\":1", with: "\"size\":0"),
      base.replacingOccurrences(
        of: "\"minimumSystemVersion\":\"15.0.0\"", with: "\"minimumSystemVersion\":\"99.0.0\""),
    ] {
      #expect(throws: UpdateError.self) {
        try Updater.validateManifest(
          Data(bad.utf8), runningVersion: "0.1.0", systemVersion: "15.0.0")
      }
    }
    let now = Date()
    #expect(UpdateSchedule.shouldCheck(now: now, lastSuccessfulCheck: nil, enabled: true))
    #expect(
      UpdateSchedule.shouldCheck(
        now: now, lastSuccessfulCheck: now.addingTimeInterval(-25 * 3600), enabled: true))
    #expect(
      !UpdateSchedule.shouldCheck(
        now: now, lastSuccessfulCheck: now.addingTimeInterval(-25 * 3600), enabled: false))
    #expect(
      !UpdateSchedule.shouldCheck(
        now: now, lastSuccessfulCheck: now.addingTimeInterval(-3600), enabled: true))
  }

  @Test
  func settingsDecodeMissingFieldsKeepsExistingState() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    setenv("MACKL_HOME", directory.path, 1)
    defer {
      unsetenv("MACKL_HOME")
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(#"{"hidden":true,"paused":true}"#.utf8).write(to: SettingsStore.file)
    #expect(SettingsStore.load() == MacklSettings(paused: true, hidden: true))
  }

  @Test
  func updateEnvironmentSeamsAreIgnoredWithoutHome() {
    let ignored = [
      "MACKL_UPDATE_BASE_URL": "http://127.0.0.1:1", "MACKL_UPDATE_KEY": "a2V5",
      "MACKL_UPDATE_APP": "/tmp/app", "MACKL_UPDATE_VERSION": "9.9.9", "MACKL_UPDATE_RUN": "check",
    ]
    let withoutHome = Updater.config(environment: ignored)
    #expect(withoutHome.home == nil)
    #expect(withoutHome.baseURL == nil)
    #expect(withoutHome.key == nil)
    #expect(withoutHome.app == nil)
    #expect(withoutHome.version == nil)
    #expect(Updater.baseURL(environment: ignored) == Updater.githubBase)
    let withHome = Updater.config(environment: ignored.merging(["MACKL_HOME": "/tmp/home"]) { $1 })
    #expect(withHome.home?.path == "/tmp/home")
    #expect(withHome.baseURL?.absoluteString == "http://127.0.0.1:1")
    #expect(withHome.key == Data(base64Encoded: "a2V5"))
    #expect(withHome.app?.path == "/tmp/app")
    #expect(withHome.version == "9.9.9")
  }
}

private final class PacketBox: @unchecked Sendable {
  var values: [(UInt32, Data)] = []
}

private final class OutputBox: @unchecked Sendable {
  private let lock = NSLock()
  private(set) var text = ""
  private(set) var exitCode: Int32?
  func append(_ data: Data) {
    lock.lock()
    text += String(decoding: data, as: UTF8.self)
    lock.unlock()
  }
  func exit(_ code: Int32) {
    lock.lock()
    exitCode = code
    lock.unlock()
  }
}

private final class Expectation: @unchecked Sendable {
  private let semaphore = DispatchSemaphore(value: 0)
  func signal() { semaphore.signal() }
  func wait(timeout: Duration) async throws {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global().async {
        if self.semaphore.wait(timeout: .now() + timeout.timeInterval) == .success {
          continuation.resume()
        } else {
          continuation.resume(throwing: TestTimeout())
        }
      }
    }
  }
}

private struct TestTimeout: Error {}

private func base64url(_ value: String) -> Data? {
  var value = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
    of: "_", with: "/")
  value += String(repeating: "=", count: (4 - value.count % 4) % 4)
  return Data(base64Encoded: value)
}

extension Data {
  fileprivate func base64URLEncodedForTest() -> String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}

extension Duration {
  fileprivate var timeInterval: TimeInterval {
    Double(components.seconds) + Double(components.attoseconds) / 1e18
  }

}

final class TestClock: @unchecked Sendable {
  var date = Date(timeIntervalSince1970: 0)
}

final class CallBox: @unchecked Sendable {
  var values: [[String]] = []

  @Test
  func testServeStatusNullMeansNoConfig() {
    #expect(Tailscale.parseServe(Data("null\n".utf8))?.isEmpty == true)
    #expect(Tailscale.parseServe(Data("{}".utf8))?.isEmpty == true)
    #expect(Tailscale.parseServe(Data("{broken".utf8)) == nil)
  }

  @Test
  func testShellDoesNotWaitForAGrandchildHoldingThePipe() {
    let started = Date()
    let result = Shell.run(
      executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo hi; sleep 20 &"],
      timeout: 5)
    #expect(String(decoding: result.output, as: UTF8.self) == "hi\n")
    #expect(Date().timeIntervalSince(started) < 4)
  }

  @Test
  func testOnlyTheInstalledAppMayAskForPermissions() {
    #expect(Permissions.isInstalled(bundleURL: URL(fileURLWithPath: "/Applications/Mackl.app")))
    #expect(
      !Permissions.isInstalled(
        bundleURL: URL(fileURLWithPath: "/tmp/build/Products/Debug/Mackl.app")))
    #expect(!Permissions.isInstalled(bundleURL: Bundle.main.bundleURL))
  }

  @Test
  func testMissingAccessibilityDoesNotLockThePhoneOut() {
    #expect(!Permissions.blocksSession(missing: ["accessibility"]))
    #expect(Permissions.blocksSession(missing: ["screen", "accessibility"]))
  }
}

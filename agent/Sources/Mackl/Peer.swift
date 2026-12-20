import Foundation
import WebRTC

struct QueuedICE: Equatable, Sendable {
  let candidate: String
  let mid: String
  let index: Int32
}

struct ICEQueue: Sendable {
  private(set) var remoteDescriptionSet = false
  private(set) var pending: [QueuedICE] = []

  mutating func add(_ candidate: QueuedICE) -> [QueuedICE] {
    guard remoteDescriptionSet else {
      pending.append(candidate)
      return []
    }
    return [candidate]
  }

  mutating func descriptionSet() -> [QueuedICE] {
    remoteDescriptionSet = true
    let values = pending
    pending.removeAll()
    return values
  }
}

final class WebRTCRuntime: @unchecked Sendable {
  static let shared = WebRTCRuntime()
  let factory: RTCPeerConnectionFactory

  private init() {
    RTCInitializeSSL()
    factory = RTCPeerConnectionFactory(
      encoderFactory: RTCDefaultVideoEncoderFactory(),
      decoderFactory: RTCDefaultVideoDecoderFactory()
    )
  }
}

final class Peer: NSObject, @unchecked Sendable {
  private let factory: RTCPeerConnectionFactory
  private let onSignal: @Sendable (String) -> Void
  private let onInput: @Sendable (Data) -> Void
  private let onInputOpen: @Sendable () -> Void
  private let onTerm: @Sendable (Data) -> Void
  private(set) var connection: RTCPeerConnection?
  private var dataChannel: RTCDataChannel?
  private var termChannel: RTCDataChannel?
  private var audioChannel: RTCDataChannel?
  private var iceQueue = ICEQueue()
  let capture: Capture

  init(
    onSignal: @escaping @Sendable (String) -> Void, onInput: @escaping @Sendable (Data) -> Void,
    onInputOpen: @escaping @Sendable () -> Void = {},
    onTerm: @escaping @Sendable (Data) -> Void
  ) {
    factory = WebRTCRuntime.shared.factory
    self.onSignal = onSignal
    self.onInput = onInput
    self.onInputOpen = onInputOpen
    self.onTerm = onTerm
    capture = Capture(factory: factory)
    super.init()
    capture.onAudioPacket = { [weak self] sequence, packet in
      self?.sendAudio(sequence: sequence, packet: packet)
    }
    capture.setDisplayChangeHandler()
  }

  /// Sets up the connection and starts capture. The server sends welcome (with the captured screen) before offer().
  func start() async throws {
    let configuration = RTCConfiguration()
    configuration.iceServers = []
    let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    guard
      let connection = factory.peerConnection(
        with: configuration, constraints: constraints, delegate: self)
    else {
      throw PeerError.connection
    }
    self.connection = connection
    let track = factory.videoTrack(with: capture.source, trackId: "screen")
    let sender = connection.add(track, streamIds: ["screen"])
    applyParameters(sender)
    if let transceiver = connection.transceivers.first(where: { $0.mediaType == .video }) {
      let codecs = factory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
      let h264 = codecs.filter { $0.name.uppercased() == "H264" }
      let other = codecs.filter { $0.name.uppercased() != "H264" }
      transceiver.setCodecPreferences(h264 + other)
    }
    let channelConfig = RTCDataChannelConfiguration()
    dataChannel = connection.dataChannel(forLabel: "input", configuration: channelConfig)
    dataChannel?.delegate = self
    termChannel = connection.dataChannel(forLabel: "term", configuration: channelConfig)
    termChannel?.delegate = self
    let audioConfig = RTCDataChannelConfiguration()
    audioConfig.isOrdered = false
    audioConfig.maxRetransmits = 0
    audioChannel = connection.dataChannel(forLabel: "audio", configuration: audioConfig)
    audioChannel?.delegate = self
    try await capture.start()
  }

  func offer() async throws {
    let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    try await makeOffer(constraints: constraints)
  }

  func answer(_ sdp: String) {
    let description = RTCSessionDescription(type: .answer, sdp: sdp)
    connection?.setRemoteDescription(description) { [weak self] error in
      guard let self, error == nil else { return }
      for candidate in self.iceQueue.descriptionSet() { self.apply(candidate) }
    }
  }

  func addICE(candidate: String, mid: String, index: Int32) {
    let value = QueuedICE(candidate: candidate, mid: mid, index: index)
    for item in iceQueue.add(value) { apply(item) }
  }

  func setPreset(_ preset: String) {
    Task { await capture.setPreset(preset) }
    applyParameters(connection?.senders.first(where: { $0.track?.kind == "video" }))
  }

  func sendStatus(_ data: Data) {
    guard let dataChannel else { return }
    _ = dataChannel.sendData(RTCDataBuffer(data: data, isBinary: false))
  }

  @discardableResult
  func sendTerm(binary data: Data) -> Bool {
    guard let termChannel else { return false }
    _ = termChannel.sendData(RTCDataBuffer(data: data, isBinary: true))
    return termChannel.bufferedAmount > 4 * 1024 * 1024
  }

  func sendTermText(_ text: String) {
    guard let data = text.data(using: .utf8), let termChannel else { return }
    _ = termChannel.sendData(RTCDataBuffer(data: data, isBinary: false))
  }

  func setSoundEnabled(_ on: Bool) { capture.setSoundEnabled(on) }

  private func sendAudio(sequence: UInt32, packet: Data) {
    guard let audioChannel, audioChannel.readyState == .open,
      audioChannel.bufferedAmount <= 64 * 1024
    else { return }
    let frame = AudioFrame.make(sequence: sequence, packet: packet)
    _ = audioChannel.sendData(RTCDataBuffer(data: frame, isBinary: true))
  }

  var termBufferedAmount: UInt64 { termChannel?.bufferedAmount ?? 0 }

  func close() {
    connection?.close()
    dataChannel?.close()
    termChannel?.close()
    capture.setSoundEnabled(false)
    audioChannel?.close()
    dataChannel = nil
    termChannel = nil
    audioChannel = nil
    connection = nil
  }

  private func makeOffer(constraints: RTCMediaConstraints) async throws {
    guard let connection else { throw PeerError.connection }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      connection.offer(for: constraints) { [weak self] sdp, error in
        guard let self, let sdp, error == nil else {
          continuation.resume(throwing: error ?? PeerError.offer)
          return
        }
        connection.setLocalDescription(sdp) { error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            self.onSignal(Self.message(type: "offer", fields: ["sdp": sdp.sdp]))
            continuation.resume()
          }
        }
      }
    }
  }

  private func apply(_ item: QueuedICE) {
    connection?.add(
      RTCIceCandidate(sdp: item.candidate, sdpMLineIndex: item.index, sdpMid: item.mid))
  }

  private func applyParameters(_ sender: RTCRtpSender?) {
    guard let sender, let preset = Preset.values[capture.preset] else { return }
    let parameters = sender.parameters
    // Screen text must stay sharp: under pressure drop frames, never resolution.
    parameters.degradationPreference = NSNumber(
      value: RTCDegradationPreference.maintainResolution.rawValue)
    for encoding in parameters.encodings {
      encoding.maxBitrateBps = NSNumber(value: preset.bitrate)
      encoding.maxFramerate = NSNumber(value: preset.fps)
    }
    sender.parameters = parameters
  }

  private static func message(type: String, fields: [String: Any]) -> String {
    var object: [String: Any] = ["type": type]
    fields.forEach { object[$0.key] = $0.value }
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
  }
}

enum PeerError: Error { case connection, offer }

extension Peer: RTCPeerConnectionDelegate {
  func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
    onSignal(
      Self.message(
        type: "ice",
        fields: [
          "candidate": candidate.sdp, "sdpMid": candidate.sdpMid ?? "",
          "sdpMLineIndex": Int(candidate.sdpMLineIndex),
        ]))
  }

  func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
  func peerConnection(
    _ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState
  ) {}
  func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
  func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
  func peerConnection(
    _ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState
  ) {}
  func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState)
  {}
  func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate])
  {}
  func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

extension Peer: RTCDataChannelDelegate {
  func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
    if dataChannel.label == "input", dataChannel.readyState == .open { onInputOpen() }
  }

  func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
    if dataChannel.label == "term" { onTerm(buffer.data) } else { onInput(buffer.data) }
  }
}

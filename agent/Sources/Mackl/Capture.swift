import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit
import WebRTC

struct Preset: Sendable {
  let width: Int
  let height: Int
  let fps: Int
  let bitrate: Int

  static let values: [String: Preset] = [
    "sharp": Preset(width: 1920, height: 1200, fps: 30, bitrate: 10_000_000),
    "auto": Preset(width: 1440, height: 900, fps: 30, bitrate: 6_000_000),
    "smooth": Preset(width: 1280, height: 800, fps: 60, bitrate: 6_000_000),
    "saver": Preset(width: 1024, height: 640, fps: 20, bitrate: 1_500_000),
  ]
}

struct ScreenInfo: Sendable {
  let width: Int
  let height: Int
  let scale: Double
}

final class Capture: NSObject, SCStreamOutput, @unchecked Sendable {
  let source: RTCVideoSource
  private let capturer = RTCVideoCapturer()
  private let audioQueue = DispatchQueue(label: "com.palashlalwani.mackl.audio")
  private var stream: SCStream?
  private var hasStreamed = false
  private var wentDark = false
  private var fakeTask: Task<Void, Never>?
  private var fakeAudioTimer: DispatchSourceTimer?
  private let audioEncoder = AudioEncoder()
  private var soundOn = false
  var onAudioPacket: (@Sendable (UInt32, Data) -> Void)?
  private(set) var preset = "auto"
  private(set) var framesSent = 0
  private(set) var screen: ScreenInfo
  private(set) var displayID: CGDirectDisplayID = CGMainDisplayID()
  private(set) var displayBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
  private(set) var headless = false
  private(set) var sourceWindow: WindowInfo?
  var sourceFrame: CGRect? { sourceWindow?.frame }
  var sourceDescription: [String: Any]? {
    guard let window = sourceWindow else { return nil }
    return ["window": window.id, "app": window.app, "title": window.title]
  }

  init(factory: RTCPeerConnectionFactory) {
    source = factory.videoSource(forScreenCast: true)
    if ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1" {
      screen = ScreenInfo(width: 1440, height: 900, scale: 2)
    } else {
      let display = NSScreen.main
      screen = ScreenInfo(
        width: Int(display?.frame.width ?? 1440), height: Int(display?.frame.height ?? 900),
        scale: Double(display?.backingScaleFactor ?? 2))
    }
    super.init()
    audioEncoder.onPacket = { [weak self] sequence, packet in
      self?.onAudioPacket?(sequence, packet)
    }
  }

  func start() async throws {
    if ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1" {
      startFakeFrames()
      return
    }

    guard let selectedID = Displays.current() else { throw CaptureError.noDisplay }
    headless = Displays.isHeadless(selectedID)
    var content: SCShareableContent?
    var display: SCDisplay?
    for attempt in 0..<16 {
      if let next = try? await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      {
        content = next
        display = next.displays.first(where: { $0.displayID == selectedID })
        if display != nil { break }
      }
      if attempt < 15 { try? await Task.sleep(for: .milliseconds(200)) }
    }
    guard let content, let display else { throw CaptureError.noDisplay }
    displayID = selectedID
    displayBounds = CGDisplayBounds(selectedID)
    screen = ScreenInfo(
      width: Int(displayBounds.width), height: Int(displayBounds.height),
      scale: Double(CGDisplayPixelsWide(selectedID)) / max(1, Double(displayBounds.width)))
    NSLog(
      "Mackl capturing display id=%u bounds=%@ headless=%@", selectedID,
      NSStringFromRect(displayBounds), headless ? "true" : "false")
    let configuration = SCStreamConfiguration()
    configuration.capturesAudio = true
    configuration.excludesCurrentProcessAudio = true
    configuration.sampleRate = 48_000
    configuration.channelCount = 2
    configuration.width = Preset.values[preset]?.width ?? 1440
    // Keep the display's own aspect ratio; the preset only sets the width. Even for H.264.
    let width = configuration.width
    let sourceWidth = sourceWindow.map { CGFloat($0.width) } ?? CGFloat(display.width)
    let sourceHeight = sourceWindow.map { CGFloat($0.height) } ?? CGFloat(display.height)
    configuration.height = (Int(CGFloat(width) * sourceHeight / max(1, sourceWidth))) & ~1
    configuration.minimumFrameInterval = CMTime(
      value: 1, timescale: CMTimeScale(Preset.values[preset]?.fps ?? 30))
    configuration.showsCursor = true
    configuration.pixelFormat = kCVPixelFormatType_32BGRA
    let filter =
      sourceWindow.flatMap { selected in
        content.windows.first(where: { Int($0.windowID) == selected.id }).map {
          SCContentFilter(desktopIndependentWindow: $0)
        }
      } ?? SCContentFilter(display: display, excludingWindows: [])
    let next = SCStream(
      filter: filter, configuration: configuration,
      delegate: nil)
    try next.addStreamOutput(
      self, type: .screen,
      sampleHandlerQueue: DispatchQueue(label: "com.palashlalwani.mackl.capture"))
    try next.addStreamOutput(
      self, type: .audio, sampleHandlerQueue: audioQueue)
    try await next.startCapture()
    stream = next
    hasStreamed = true
  }

  func setDisplayChangeHandler() {
    Displays.observe { [weak self] in
      guard let self, self.stream != nil, Displays.current() != self.displayID else { return }
      Task { await self.restartAfterDisplayChange() }
    }
  }

  private func restartAfterDisplayChange() async {
    try? await stream?.stopCapture()
    stream = nil
    try? await start()
  }

  func setSource(windowID: Int?) async {
    if let windowID, let windows = try? await WindowSource.list() {
      sourceWindow = windows.first(where: { $0.id == windowID })
    } else {
      sourceWindow = nil
    }
    fakeTask?.cancel()
    try? await stream?.stopCapture()
    stream = nil
    do {
      try await start()
    } catch {
      sourceWindow = nil
      try? await start()
    }
  }

  /// Status tick: a stream does not survive the screen going dark, and macOS sends no display change for it.
  /// Start it again once the screen is back.
  func recoverFromDarkScreen() async {
    guard hasStreamed else { return }
    if Displays.current() == nil {
      wentDark = true
    } else if wentDark {
      await restartAfterDisplayChange()
      wentDark = stream == nil  // not capturable yet: try again on the next tick
    }
  }

  /// Status tick: follow a moved window, restart on resize, whole display once it is gone.
  func refreshSource() async {
    guard let current = sourceWindow, let windows = try? await WindowSource.list() else { return }
    switch WindowSource.update(current: current, in: windows) {
    case .keep: break
    case .moved(let found): sourceWindow = found
    case .resized: await setSource(windowID: current.id)
    case .gone: await setSource(windowID: nil)
    }
  }

  func setPreset(_ name: String) async {
    guard Preset.values[name] != nil else { return }
    preset = name
    fakeTask?.cancel()
    try? await stream?.stopCapture()
    stream = nil
    try? await start()
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    if type == .audio {
      audioEncoder.encode(sampleBuffer)
    } else if let imageBuffer = sampleBuffer.imageBuffer {
      send(
        imageBuffer: imageBuffer, timestamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }
  }

  func setSoundEnabled(_ on: Bool) {
    audioQueue.async { [weak self] in
      guard let self else { return }
      self.soundOn = on
      if on {
        self.audioEncoder.start()
        if ProcessInfo.processInfo.environment["MACKL_FAKE_CAPTURE"] == "1" {
          self.startFakeAudio()
        }
      } else {
        self.fakeAudioTimer?.cancel()
        self.fakeAudioTimer = nil
        self.audioEncoder.stop()
      }
    }
  }

  private func send(imageBuffer: CVPixelBuffer, timestamp: CMTime) {
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: imageBuffer), rotation: ._0,
      timeStampNs: Int64(CMTimeGetSeconds(timestamp) * 1_000_000_000))
    source.capturer(capturer, didCapture: frame)
    framesSent += 1
  }

  private func startFakeFrames() {
    let current = Preset.values[preset] ?? Preset.values["auto"]!
    let width = sourceWindow?.width ?? current.width
    let height = sourceWindow?.height ?? current.height
    fakeTask = Task { [weak self] in
      while !Task.isCancelled {
        let phase = self?.framesSent ?? 0
        if let buffer = Self.makePattern(width: width, height: height, phase: phase) {
          self?.send(
            imageBuffer: buffer,
            timestamp: CMTime(
              seconds: CFAbsoluteTimeGetCurrent(), preferredTimescale: 1_000_000_000))
        }
        try? await Task.sleep(for: .milliseconds(max(1, 1000 / current.fps)))
      }
    }
  }

  private func startFakeAudio() {
    fakeAudioTimer?.cancel()
    var phase = 0
    let timer = DispatchSource.makeTimerSource(flags: [], queue: audioQueue)
    timer.setEventHandler { [weak self] in
      guard let self, self.soundOn,
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)
      else { return }
      pcm.frameLength = 1024
      for channel in 0..<2 {
        let samples = pcm.floatChannelData![channel]
        for frame in 0..<1024 {
          samples[frame] = sin(Float(phase + frame) * 2 * .pi * 440 / 48_000) * 0.3
        }
      }
      phase += 1024
      self.audioEncoder.encode(pcm)
    }
    timer.schedule(deadline: .now(), repeating: .nanoseconds(21_333_333))
    timer.resume()
    fakeAudioTimer = timer
  }

  /// Grey frame with a white vertical bar that moves 8 px per frame.
  private static func makePattern(width: Int, height: Int, phase: Int) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
    guard let buffer else { return nil }
    CVPixelBufferLockBaseAddress(buffer, [])
    if let base = CVPixelBufferGetBaseAddress(buffer) {
      memset(base, 40, CVPixelBufferGetDataSize(buffer))
      let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
      let barX = (phase * 8) % max(1, width - 40)
      for row in 0..<height {
        memset(base + row * rowBytes + barX * 4, 255, 40 * 4)
      }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
  }
}

enum CaptureError: Error { case noDisplay }

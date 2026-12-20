import AVFoundation
import CoreMedia
import Foundation

enum AudioFrame {
  static func make(sequence: UInt32, packet: Data) -> Data {
    var frame = Data([
      UInt8(truncatingIfNeeded: sequence >> 24),
      UInt8(truncatingIfNeeded: sequence >> 16),
      UInt8(truncatingIfNeeded: sequence >> 8),
      UInt8(truncatingIfNeeded: sequence),
    ])
    frame.append(packet)
    return frame
  }
}

final class AudioEncoder: @unchecked Sendable {
  private let outputFormat: AVAudioFormat
  private var converter: AVAudioConverter?
  private(set) var sequence: UInt32 = 0
  private(set) var enabled = false
  var onPacket: (@Sendable (UInt32, Data) -> Void)?

  init() {
    var description = AudioStreamBasicDescription(
      mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
      mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
      mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
    outputFormat = AVAudioFormat(streamDescription: &description)!
  }

  func start() {
    enabled = true
    sequence = 0
  }

  func stop() {
    enabled = false
    converter = nil
  }

  func encode(_ sampleBuffer: CMSampleBuffer) {
    guard enabled, let pcm = makePCM(sampleBuffer) else { return }
    encode(pcm)
  }

  func encode(_ pcm: AVAudioPCMBuffer) {
    guard enabled else { return }
    if converter == nil {
      converter = AVAudioConverter(from: pcm.format, to: outputFormat)
      converter?.bitRate = 96_000
    }
    guard let converter else { return }
    let packetCapacity: AVAudioPacketCount = 8
    let output = AVAudioCompressedBuffer(
      format: outputFormat, packetCapacity: packetCapacity, maximumPacketSize: 4096)
    var error: NSError?
    var supplied = false
    while true {
      output.packetCount = 0
      output.byteLength = 0
      let status = converter.convert(to: output, error: &error) { _, inputStatus in
        guard !supplied else {
          inputStatus.pointee = .noDataNow
          return nil
        }
        supplied = true
        inputStatus.pointee = .haveData
        return pcm
      }
      for index in 0..<Int(output.packetCount) {
        guard let description = output.packetDescriptions?[index] else { continue }
        let packet = Data(
          bytes: output.data.advanced(by: Int(description.mStartOffset)),
          count: Int(description.mDataByteSize))
        let value = sequence
        sequence &+= 1
        onPacket?(value, packet)
      }
      guard error == nil, output.packetCount > 0, status == .haveData else { return }
    }
  }

  private func makePCM(_ sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
    guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
      let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description)
    else { return nil }
    guard let format = AVAudioFormat(streamDescription: streamDescription) else { return nil }
    let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
      return nil
    }
    buffer.frameLength = frames
    let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
      sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
    return status == noErr ? buffer : nil
  }
}

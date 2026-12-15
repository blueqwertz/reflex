import AVFoundation

/// Conversions between AVAudioPCMBuffer and the 16 kHz mono Float samples the speech models use.
public enum PCMConversion {
  public static let sampleRate: Double = 16_000

  public static let monoFormat = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!

  public enum Failure: Error { case converterUnavailable, bufferAllocation, conversion(String) }

  /// Wraps 16 kHz mono samples in a buffer of that format.
  public static func buffer(from samples: [Float]) throws -> AVAudioPCMBuffer {
    guard let buffer = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))
    else { throw Failure.bufferAllocation }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source in
      buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
    }
    return buffer
  }

  /// Converts a buffer to `format` (one shot, whole buffer).
  public static func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
    if buffer.format == format { return buffer }
    guard let converter = AVAudioConverter(from: buffer.format, to: format) else { throw Failure.converterUnavailable }
    let ratio = format.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1024
    guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw Failure.bufferAllocation }
    nonisolated(unsafe) var consumed = false
    var error: NSError?
    let status = converter.convert(to: output, error: &error) { _, inputStatus in
      if consumed {
        inputStatus.pointee = .endOfStream
        return nil
      }
      consumed = true
      inputStatus.pointee = .haveData
      return buffer
    }
    if status == .error { throw Failure.conversion(error?.localizedDescription ?? "unknown") }
    return output
  }

  /// The first channel as Float samples (buffer must be Float32).
  public static func samples(of buffer: AVAudioPCMBuffer) -> [Float] {
    guard let data = buffer.floatChannelData else { return [] }
    return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
  }
}

/// Streaming converter from the microphone's native format to 16 kHz mono Float.
///
/// Multichannel input is reduced to its first channel before resampling: with voice processing
/// the input node reports a discrete layout (e.g. 3 channels, 24 kHz on a MacBook) that
/// `AVAudioConverter` cannot map to mono and turns into silence. Channel 0 carries the processed
/// voice signal.
public final class StreamingResampler {
  private let converter: AVAudioConverter
  private let input: AVAudioFormat
  private let output: AVAudioFormat

  public init?(from format: AVAudioFormat) {
    output = PCMConversion.monoFormat
    guard
      let input = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: input, to: output)
    else { return nil }
    self.input = input
    self.converter = converter
  }

  public func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
    guard let mono = firstChannel(of: buffer) else { return [] }
    let ratio = output.sampleRate / input.sampleRate
    let capacity = AVAudioFrameCount((Double(mono.frameLength) * ratio).rounded(.up)) + 64
    guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
    nonisolated(unsafe) var consumed = false
    var error: NSError?
    // `.noDataNow` keeps the converter's resampling state between calls (no end-of-stream).
    _ = converter.convert(to: out, error: &error) { _, status in
      if consumed {
        status.pointee = .noDataNow
        return nil
      }
      consumed = true
      status.pointee = .haveData
      return mono
    }
    return PCMConversion.samples(of: out)
  }

  /// Channel 0 of a Float32 (or Int16) buffer as a mono Float32 buffer at the input rate.
  private func firstChannel(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    let frames = Int(buffer.frameLength)
    guard frames > 0, let mono = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: buffer.frameLength) else { return nil }
    mono.frameLength = buffer.frameLength
    let target = mono.floatChannelData![0]
    let stride = buffer.format.isInterleaved ? Int(buffer.format.channelCount) : 1
    if let data = buffer.floatChannelData {
      for i in 0..<frames { target[i] = data[0][i * stride] }
    } else if let data = buffer.int16ChannelData {
      for i in 0..<frames { target[i] = Float(data[0][i * stride]) / 32768 }
    } else {
      return nil
    }
    return mono
  }
}

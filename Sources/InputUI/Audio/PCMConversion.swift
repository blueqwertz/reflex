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
public final class StreamingResampler {
  private let converter: AVAudioConverter
  private let output: AVAudioFormat

  public init?(from input: AVAudioFormat) {
    output = PCMConversion.monoFormat
    guard let converter = AVAudioConverter(from: input, to: output) else { return nil }
    self.converter = converter
  }

  public func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
    let ratio = output.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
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
      return buffer
    }
    return PCMConversion.samples(of: out)
  }
}

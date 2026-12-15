import AVFoundation
import ReflexCore

/// Microphone capture for push-to-talk (VOICE.md): AVAudioEngine with Apple's voice processing
/// (echo cancellation, noise suppression), converted to 16 kHz mono Float for the speech models.
///
/// The engine runs only between `start` and `stop`, so the orange microphone indicator in the
/// menu bar is on exactly while the user holds the key.
public final class Microphone: @unchecked Sendable {
  private let engine = AVAudioEngine()
  private let lock = NSLock()
  private var running = false
  private let log = ReflexLog.logger("voice")

  public init() {}

  public enum Failure: Error, CustomStringConvertible {
    case noInputFormat
    case converterUnavailable

    public var description: String {
      switch self {
      case .noInputFormat: "no microphone input available"
      case .converterUnavailable: "cannot convert microphone audio to 16 kHz mono"
      }
    }
  }

  /// Starts capturing; `onSamples` gets 16 kHz mono chunks on an audio thread.
  public func start(voiceProcessing: Bool = true, onSamples: @escaping @Sendable ([Float]) -> Void) throws {
    lock.lock()
    defer { lock.unlock() }
    guard !running else { return }
    let input = engine.inputNode
    if voiceProcessing {
      do {
        try input.setVoiceProcessingEnabled(true)
      } catch {
        // Not fatal: some devices (e.g. some USB interfaces) refuse it.
        log.warning("voice processing unavailable: \(String(describing: error))")
      }
    }
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInputFormat }
    log.notice(
      "microphone: \(format.channelCount, privacy: .public) ch, \(format.sampleRate, privacy: .public) Hz, voice processing \(input.isVoiceProcessingEnabled, privacy: .public)")
    guard let resampler = StreamingResampler(from: format) else { throw Failure.converterUnavailable }
    // ~50 ms buffers at the device rate.
    let bufferSize = AVAudioFrameCount(format.sampleRate / 20)
    input.installTap(onBus: 0, bufferSize: bufferSize, format: format) { buffer, _ in
      let samples = resampler.convert(buffer)
      if !samples.isEmpty { onSamples(samples) }
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      throw error
    }
    running = true
  }

  public func stop() {
    lock.lock()
    defer { lock.unlock() }
    guard running else { return }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    running = false
  }
}

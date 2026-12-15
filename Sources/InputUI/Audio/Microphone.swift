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
  private struct Prepared {
    let voiceProcessing: Bool
    let format: AVAudioFormat
    let resampler: StreamingResampler
  }
  private var prepared: Prepared?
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

  /// Sets up the input (voice processing, format, resampler) without capturing, so `start` only
  /// has to start the engine. Voice processing took ~2 s per press when set up in `start`, which
  /// cut off the start of the sentence. Safe to call again; the work is done once per setting.
  public func prepare(voiceProcessing: Bool = true) throws {
    lock.lock()
    defer { lock.unlock() }
    try prepareLocked(voiceProcessing: voiceProcessing)
  }

  private func prepareLocked(voiceProcessing: Bool) throws {
    if let prepared, prepared.voiceProcessing == voiceProcessing { return }
    let began = ContinuousClock.now
    let input = engine.inputNode
    if input.isVoiceProcessingEnabled != voiceProcessing {
      do {
        try input.setVoiceProcessingEnabled(voiceProcessing)
      } catch {
        // Not fatal: some devices (e.g. some USB interfaces) refuse it.
        log.warning("voice processing unavailable: \(String(describing: error))")
      }
    }
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInputFormat }
    guard let resampler = StreamingResampler(from: format) else { throw Failure.converterUnavailable }
    engine.prepare()
    prepared = Prepared(voiceProcessing: voiceProcessing, format: format, resampler: resampler)
    let ms = Int((ContinuousClock.now - began) / .milliseconds(1))
    log.notice(
      "microphone prepared: \(format.channelCount, privacy: .public) ch, \(format.sampleRate, privacy: .public) Hz, voice processing \(input.isVoiceProcessingEnabled, privacy: .public), \(ms, privacy: .public) ms")
  }

  /// Starts capturing; `onSamples` gets 16 kHz mono chunks on an audio thread.
  public func start(voiceProcessing: Bool = true, onSamples: @escaping @Sendable ([Float]) -> Void) throws {
    lock.lock()
    defer { lock.unlock() }
    guard !running else { return }
    let began = ContinuousClock.now
    try prepareLocked(voiceProcessing: voiceProcessing)
    guard let prepared else { throw Failure.noInputFormat }
    let input = engine.inputNode
    let resampler = prepared.resampler
    // ~50 ms buffers at the device rate.
    let bufferSize = AVAudioFrameCount(prepared.format.sampleRate / 20)
    input.installTap(onBus: 0, bufferSize: bufferSize, format: prepared.format) { buffer, _ in
      let samples = resampler.convert(buffer)
      if !samples.isEmpty { onSamples(samples) }
    }
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      // The device may have changed (format, route): set up again next time.
      self.prepared = nil
      throw error
    }
    running = true
    log.notice("microphone started in \(Int((ContinuousClock.now - began) / .milliseconds(1)), privacy: .public) ms")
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

import FluidAudio
import Foundation
import ReflexCore

/// Silero VAD (Core ML, FluidAudio) behind `VoiceActivityDetector`. The model judges chunks of
/// 4096 samples (256 ms); the live loop adopts that as its frame size. Hysteresis as in Silero:
/// speech starts at `threshold` and continues while the probability stays above
/// `threshold − 0.15`.
public final class SileroVoiceActivityDetector: VoiceActivityDetector, @unchecked Sendable {
  public let frameSamples = VadManager.chunkSize
  private let manager: VadManager
  private let threshold: Float
  // Guarded by `lock`; the live loop calls from one task at a time.
  private let lock = NSLock()
  private var state: VadStreamState
  private var speaking = false

  /// Loads (and on first use downloads) the Silero model.
  public static func load(threshold: Float = 0.5) async throws -> SileroVoiceActivityDetector {
    let manager = try await VadManager(config: VadConfig(defaultThreshold: threshold))
    let state = await manager.makeStreamState()
    return SileroVoiceActivityDetector(manager: manager, state: state, threshold: threshold)
  }

  private init(manager: VadManager, state: VadStreamState, threshold: Float) {
    self.manager = manager
    self.state = state
    self.threshold = threshold
  }

  public func reset() async {
    let fresh = await manager.makeStreamState()
    lock.withLock {
      state = fresh
      speaking = false
    }
  }

  public func isSpeech(_ frame: [Float]) async throws -> Bool {
    let current = lock.withLock { state }
    let result = try await manager.processStreamingChunk(frame, state: current)
    return lock.withLock {
      state = result.state
      let p = result.probability
      speaking = speaking ? p >= threshold - 0.15 : p >= threshold
      return speaking
    }
  }
}

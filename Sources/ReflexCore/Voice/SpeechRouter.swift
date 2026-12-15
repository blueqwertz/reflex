import Foundation

/// Sends partial passes to one model and commits to another ("Genauigkeit: Hoch", VOICE.md):
/// e.g. Cohere Nano for the live preview and a larger model for the final text. With no commit
/// model it is the partial model alone.
public struct SpeechRouter: SpeechToText {
  public let partial: any SpeechToText
  public let commit: (any SpeechToText)?

  public init(partial: any SpeechToText, commit: (any SpeechToText)?) {
    self.partial = partial
    self.commit = commit
  }

  public var descriptor: ModelDescriptor { (commit ?? partial).descriptor }

  public var capabilities: SpeechCapabilities {
    var c = partial.capabilities
    // Forced commits need word timings from the model that commits.
    c.wordTimestamps = (commit ?? partial).capabilities.wordTimestamps
    return c
  }

  public func prepare(progress: (@Sendable (Double) -> Void)?) async throws {
    try await partial.prepare(progress: progress)
    try await commit?.prepare(progress: progress)
  }

  public func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> Transcript {
    if options.purpose == .final, let commit {
      return try await commit.transcribe(samples, options: options)
    }
    return try await partial.transcribe(samples, options: options)
  }
}

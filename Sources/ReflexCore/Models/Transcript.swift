import Foundation

public struct WordTiming: Codable, Sendable, Equatable {
  public var text: String
  /// Seconds from the start of the transcribed audio.
  public var start: Double
  public var end: Double

  public init(text: String, start: Double, end: Double) {
    self.text = text
    self.start = start
    self.end = end
  }
}

public struct Transcript: Sendable, Equatable {
  public var text: String
  public var words: [WordTiming]?
  /// The language the model used or detected (ISO 639-1), when it says.
  public var language: String?
  public var elapsed: Duration

  public init(text: String, words: [WordTiming]? = nil, language: String? = nil, elapsed: Duration = .zero) {
    self.text = text
    self.words = words
    self.language = language
    self.elapsed = elapsed
  }
}

public enum TranscriptionMode: String, Codable, Sendable, CaseIterable {
  /// Fillers and repetitions dropped (commands).
  case clean
  /// As spoken (dictation).
  case verbatim
}

public struct TranscriptionOptions: Sendable, Equatable {
  /// ISO 639-1 code, or nil to let the model detect it.
  public var language: String?
  public var mode: TranscriptionMode
  public var wordTimestamps: Bool
  /// Partial (live preview) vs. final (commit) pass. Adapters may pick a faster model for partials.
  public var purpose: Purpose

  public enum Purpose: String, Sendable { case partial, final }

  public init(language: String?, mode: TranscriptionMode, wordTimestamps: Bool = false, purpose: Purpose = .final) {
    self.language = language
    self.mode = mode
    self.wordTimestamps = wordTimestamps
    self.purpose = purpose
  }
}

import Foundation

/// What a cleaner may use to fix misheard words: names on screen and notes from earlier tasks.
public struct TranscriptHints: Sendable, Equatable {
  public var frontmostApp: String?
  public var runningApps: [String]
  /// Notes from the agent's memory that may name things the user says.
  public var notes: [String]
  public var language: String

  public init(frontmostApp: String? = nil, runningApps: [String] = [], notes: [String] = [], language: String = "de") {
    self.frontmostApp = frontmostApp
    self.runningApps = runningApps
    self.notes = notes
    self.language = language
  }
}

/// A fast language model that fixes speech-recognition errors in a dictated command before it is
/// sent ("öffne oif.at" → "öffne orf.at"). It must not answer, rephrase or translate.
public protocol TranscriptCleaning: Sendable {
  func clean(_ transcript: String, hints: TranscriptHints) async throws -> String
}

public enum TranscriptCleanup {
  /// The cleaned text if it looks like a correction of the original, else the original. A model
  /// that answered the command or rewrote it changes the length a lot; that is rejected.
  public static func accept(original: String, cleaned: String) -> String {
    let result = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    let source = original.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !result.isEmpty, !source.isEmpty else { return original }
    let ratio = Double(result.count) / Double(source.count)
    let slack = source.count < 20 ? 0.5 : 0.35
    guard ratio >= 1 - slack - 0.1, ratio <= 1 + slack else { return original }
    return result
  }

  /// Runs the cleaner and falls back to the original on any error.
  public static func run(
    _ cleaner: any TranscriptCleaning, transcript: String, hints: TranscriptHints
  ) async -> String {
    do {
      return accept(original: transcript, cleaned: try await cleaner.clean(transcript, hints: hints))
    } catch {
      return transcript
    }
  }
}

import AVFoundation
import Foundation
import ReflexCore
import Speech

/// Apple's on-device `SpeechAnalyzer` / `SpeechTranscriber` (macOS 26) behind `SpeechToText`:
/// the second adapter (§11 rule 7) and the fallback when the Cohere model is not available.
/// Each call is a one-shot analysis of the given samples; the live loop decides what to send.
public final class AppleSpeechToText: SpeechToText {
  public let descriptor: ModelDescriptor
  public let capabilities: SpeechCapabilities
  private let locale: Locale

  public enum Failure: Error { case unsupportedLocale(String), noAudioFormat }

  public init(settings: ModelSettings, language: String) {
    locale = Locale(identifier: language)
    descriptor = ModelDescriptor(role: .speech, provider: settings.provider, modelId: settings.modelId)
    capabilities = SpeechCapabilities(
      languages: [language], detectsLanguage: false, wordTimestamps: false, typicalLatency: 0.3, runsLocally: true)
  }

  private func makeTranscriber() -> SpeechTranscriber {
    SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
  }

  public func prepare(progress: (@Sendable (Double) -> Void)?) async throws {
    guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
      throw Failure.unsupportedLocale(locale.identifier)
    }
    _ = supported
    let transcriber = makeTranscriber()
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
      try await request.downloadAndInstall()
    }
    progress?(1)
  }

  public func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> Transcript {
    let started = ContinuousClock.now
    let transcriber = makeTranscriber()
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
      throw Failure.noAudioFormat
    }
    let buffer = try PCMConversion.convert(try PCMConversion.buffer(from: samples), to: format)

    // Collect results while the analyzer runs.
    let collector = Task {
      var text = ""
      for try await result in transcriber.results where result.isFinal {
        text += String(result.text.characters)
      }
      return text
    }
    let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream()
    continuation.yield(AnalyzerInput(buffer: buffer))
    continuation.finish()
    try await analyzer.start(inputSequence: input)
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    let text = try await collector.value
    return Transcript(
      text: text.trimmingCharacters(in: .whitespacesAndNewlines),
      language: options.language,
      elapsed: ContinuousClock.now - started)
  }
}

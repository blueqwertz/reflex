import Foundation
import InputUI
import Minds
import ReflexCore

/// Maps the provider names in the settings to adapters (§11). The only place that knows the
/// concrete model classes; everything else sees `SpeechToText`, `DecisionModel`, `ReasoningModel`.
enum ModelFactory {
  enum Failure: Error, CustomStringConvertible {
    case unknownProvider(role: String, provider: String)
    case missingKey(SecretKey)

    var description: String {
      switch self {
      case .unknownProvider(let role, let provider): "unknown \(role) provider '\(provider)'"
      case .missingKey(let key): "API key missing: \(key.displayName)"
      }
    }
  }

  static func speech(_ model: ModelSettings, language: String?) throws -> any SpeechToText {
    switch model.provider {
    case "cohere-fluidaudio": return try CohereSpeechToText(settings: model)
    case "apple-speech": return AppleSpeechToText(settings: model, language: language ?? "de")
    default: throw Failure.unknownProvider(role: "speech", provider: model.provider)
    }
  }

  static func speech(for settings: ReflexSettings) throws -> any SpeechToText {
    let partial = try speech(settings.speech, language: settings.speechLanguage)
    let commit = try settings.speechCommit.map { try speech($0, language: settings.speechLanguage) }
    return commit == nil ? partial : SpeechRouter(partial: partial, commit: commit)
  }

  static func decision(_ model: ModelSettings, secrets: any SecretStore) throws -> any DecisionModel {
    switch model.provider {
    case "typesafe": return try JevDecisionModel(settings: model, apiKey: secrets.secret(.typesafe))
    default: throw Failure.unknownProvider(role: "decision", provider: model.provider)
    }
  }

  /// Any language-model provider of the catalog (Phase 8); the wire format decides the adapter.
  static func reasoning(_ model: ModelSettings, secrets: any SecretStore) throws -> any ReasoningModel {
    switch ProviderCatalog.info(model.provider)?.api {
    case .anthropicMessages:
      return try ClaudeReasoningModel(settings: model, apiKey: secrets.secret(.anthropic))
    case .chatCompletions:
      return try ChatCompletionsReasoningModel(
        settings: model, apiKey: secrets.secret(ChatCompletionsReasoningModel.secretKey(for: model)))
    case .jev, nil:
      throw Failure.unknownProvider(role: "reasoning", provider: model.provider)
    }
  }

  /// The streaming model for direct answers (`ReflexSettings.answerModel`); nil when off or its
  /// key is missing.
  static func answerer(_ settings: ReflexSettings, secrets: any SecretStore) -> (any AnswerStreaming)? {
    guard settings.directAnswers, let model = settings.answerModel else { return nil }
    switch ProviderCatalog.info(model.provider)?.api {
    case .anthropicMessages:
      return try? StreamingAnswerer(settings: model, apiKey: secrets.secret(.anthropic), wire: .anthropic)
    case .chatCompletions:
      return try? StreamingAnswerer(
        settings: model, apiKey: secrets.secret(ChatCompletionsReasoningModel.secretKey(for: model)),
        wire: .chatCompletions)
    case .jev, nil:
      return nil
    }
  }

  /// The fast model that cleans dictated commands (`ReflexSettings.cleanupModel`); nil when off
  /// or its key is missing.
  static func cleaner(_ settings: ReflexSettings, secrets: any SecretStore) -> (any TranscriptCleaning)? {
    guard let model = settings.cleanupModel else { return nil }
    return (try? reasoning(model, secrets: secrets)) as? any TranscriptCleaning
  }
}

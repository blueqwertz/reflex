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

  static func reasoning(_ model: ModelSettings, secrets: any SecretStore) throws -> any ReasoningModel {
    switch model.provider {
    case "anthropic": return try ClaudeReasoningModel(settings: model, apiKey: secrets.secret(.anthropic))
    case "cerebras", "groq", "openrouter", "openai-compatible":
      return try ChatCompletionsReasoningModel(
        settings: model, apiKey: secrets.secret(ChatCompletionsReasoningModel.secretKey(for: model)))
    default: throw Failure.unknownProvider(role: "reasoning", provider: model.provider)
    }
  }
}

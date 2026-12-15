import Foundation

/// A model provider the user can connect with an API key (Phase 8). Everything the app needs to
/// talk to it lives here as data; adapters only know the wire format (`api`).
public struct ProviderInfo: Sendable, Identifiable, Equatable {
  public enum API: String, Sendable {
    /// Anthropic Messages API (Claude adapter).
    case anthropicMessages
    /// OpenAI-compatible `chat/completions` with JSON-schema output.
    case chatCompletions
    /// TypeSafe Jev decision API (System 1 only).
    case jev
  }

  /// Value of `ModelSettings.provider`.
  public var id: String
  public var displayName: String
  public var secretKey: SecretKey
  public var api: API
  /// Endpoint the adapter posts to.
  public var endpoint: String
  /// `GET` lists the models (`data[].id`); nil if the provider has no such list.
  public var modelsEndpoint: String?
  /// Where to create a key.
  public var keyURL: String
  /// Roles (`decision`, `planner`, `reasoning`) this provider can fill.
  public var roles: Set<String>
  /// Suggestions per role before the user loads the provider's model list.
  public var suggestedModels: [String: [String]]
  /// Parameters a model of this provider starts with, per role.
  public var parameters: [String: [String: String]]

  public var isLLM: Bool { api != .jev }
}

public enum ProviderCatalog {
  static let anthropicParams = ["anthropicVersion": "2026-10-21"]

  public static let all: [ProviderInfo] = [
    ProviderInfo(
      id: "anthropic", displayName: "Anthropic (Claude)", secretKey: .anthropic, api: .anthropicMessages,
      endpoint: "https://api.anthropic.com/v1/messages", modelsEndpoint: "https://api.anthropic.com/v1/models",
      keyURL: "https://platform.claude.com/settings/keys", roles: ["planner", "reasoning"],
      suggestedModels: [
        "planner": ["claude-haiku-5-5", "claude-sonnet-5-5"],
        "reasoning": ["claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2"],
      ],
      parameters: [
        "planner": anthropicParams.merging(["maxTokens": "4096", "timeoutSeconds": "30", "effort": "low"]) { $1 },
        "reasoning": anthropicParams.merging(["maxTokens": "8192", "timeoutSeconds": "90", "effort": "medium"]) { $1 },
      ]),
    ProviderInfo(
      id: "openai", displayName: "OpenAI", secretKey: .openai, api: .chatCompletions,
      endpoint: "https://api.openai.com/v1/chat/completions", modelsEndpoint: "https://api.openai.com/v1/models",
      keyURL: "https://platform.openai.com/api-keys", roles: ["planner", "reasoning"], suggestedModels: [:],
      parameters: chatParams),
    ProviderInfo(
      id: "openrouter", displayName: "OpenRouter", secretKey: .openrouter, api: .chatCompletions,
      endpoint: "https://openrouter.ai/api/v1/chat/completions", modelsEndpoint: "https://openrouter.ai/api/v1/models",
      keyURL: "https://openrouter.ai/settings/keys", roles: ["planner", "reasoning"],
      suggestedModels: [
        "planner": ["deepseek/deepseek-v4.1-flash-1214", "qwen/qwen3.8-27b", "nvidia/nemotron-3.5-super-vl"],
        "reasoning": ["anthropic/claude-sonnet-5-5", "deepseek/deepseek-v4.1-flash-1214"],
      ],
      parameters: [
        "planner": [
          "maxTokens": "4096", "timeoutSeconds": "15", "reasoningEffort": "none", "retries": "1",
          "providerSort": "throughput", "requireParameters": "true",
        ],
        "reasoning": ["maxTokens": "8192", "timeoutSeconds": "90", "requireParameters": "true"],
      ]),
    ProviderInfo(
      id: "google", displayName: "Google (Gemini)", secretKey: .google, api: .chatCompletions,
      endpoint: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
      modelsEndpoint: "https://generativelanguage.googleapis.com/v1beta/openai/models",
      keyURL: "https://aistudio.google.com/apikey", roles: ["planner", "reasoning"],
      suggestedModels: [:], parameters: chatParams),
    ProviderInfo(
      id: "groq", displayName: "Groq", secretKey: .groq, api: .chatCompletions,
      endpoint: "https://api.groq.com/openai/v1/chat/completions", modelsEndpoint: "https://api.groq.com/openai/v1/models",
      keyURL: "https://console.groq.com/keys", roles: ["planner", "reasoning"],
      suggestedModels: ["planner": ["openai/gpt-oss-120b"]], parameters: chatParams),
    ProviderInfo(
      id: "cerebras", displayName: "Cerebras", secretKey: .cerebras, api: .chatCompletions,
      endpoint: "https://api.cerebras.ai/v1/chat/completions", modelsEndpoint: "https://api.cerebras.ai/v1/models",
      keyURL: "https://cloud.cerebras.ai", roles: ["planner", "reasoning"],
      suggestedModels: ["planner": ["qwen-3.8-27b", "gpt-oss-120b"]],
      parameters: chatParams.merging(["planner": ["maxTokens": "4096", "timeoutSeconds": "15", "reasoningEffort": "none", "retries": "1"]]) { $1 }),
    ProviderInfo(
      id: "typesafe", displayName: "TypeSafe (Jev)", secretKey: .typesafe, api: .jev,
      endpoint: "https://api.typesafe.ai/v1/systemone", modelsEndpoint: nil,
      keyURL: "https://typesafe.ai", roles: ["decision"],
      suggestedModels: ["decision": ["jev-latest", "jev-1.14.0", "jev-1.13.0"]],
      parameters: ["decision": ["timeoutSeconds": "10"]]),
  ]

  static let chatParams: [String: [String: String]] = [
    "planner": ["maxTokens": "4096", "timeoutSeconds": "15", "retries": "1"],
    "reasoning": ["maxTokens": "8192", "timeoutSeconds": "90"],
  ]

  public static func info(_ provider: String) -> ProviderInfo? {
    all.first { $0.id == provider }
  }

  public static func providers(for role: String) -> [ProviderInfo] {
    all.filter { $0.roles.contains(role) }
  }

  /// Settings for a model of `provider` in `role`: catalog endpoint and start parameters.
  public static func template(provider: String, modelId: String, role: String) -> ModelSettings? {
    guard let info = info(provider) else { return nil }
    return ModelSettings(
      provider: provider, modelId: modelId, endpoint: info.endpoint,
      parameters: info.parameters[role] ?? info.parameters["reasoning"] ?? [:])
  }

  /// Providers whose key is in the store.
  public static func connected(_ secrets: any SecretStore) -> Set<String> {
    Set(all.filter { secrets.secret($0.secretKey) != nil }.map(\.id))
  }
}

extension ReflexSettings {
  /// Models offered for `role`: the configured offers, the catalog's suggestions and the models
  /// loaded from a provider (`knownModels`), each only for connected providers, plus `current`.
  public func choices(for role: String, current: ModelSettings?, connected: Set<String>) -> [ModelChoice] {
    var list: [ModelChoice] = []
    func add(_ c: ModelChoice) { if !list.contains(c) { list.append(c) } }
    for raw in offeredModels[role] ?? [] {
      if let c = ModelChoice(raw), connected.contains(c.provider) { add(c) }
    }
    for info in ProviderCatalog.providers(for: role) where connected.contains(info.id) {
      for model in info.suggestedModels[role] ?? [] { add(ModelChoice(provider: info.id, modelId: model)) }
    }
    for (provider, models) in knownModels.sorted(by: { $0.key < $1.key })
    where connected.contains(provider) && (ProviderCatalog.info(provider)?.roles.contains(role) ?? false) {
      for model in models { add(ModelChoice(provider: provider, modelId: model)) }
    }
    if let current { add(ModelChoice(current)) }
    return list
  }
}

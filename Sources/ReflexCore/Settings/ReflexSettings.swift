import Foundation

/// All user-adjustable configuration. Stored as JSON (`SettingsStore`); every field has a default
/// so older files decode after new fields are added. Hot keys are stored by KeyboardShortcuts in
/// UserDefaults, not here.
public struct ReflexSettings: Codable, Sendable, Equatable {
  // Models per role (§11).
  public var speech: ModelSettings
  /// Optional second speech model for commits ("Genauigkeit: Hoch", VOICE.md).
  public var speechCommit: ModelSettings?
  public var decision: ModelSettings
  /// Fast model for the first plan of a task (Phase 7). Nil plans with `reasoning`.
  public var planner: ModelSettings?
  /// Repairs, and the fallback when the planner fails.
  public var reasoning: ModelSettings
  /// Optional model for difficult repairs.
  public var reasoningDifficult: ModelSettings?

  /// Models the settings window offers per role (configuration, not code; §11 rule 4).
  public var offeredModels: [String: [String]]
  /// Model ids loaded from a provider's model list, per provider id (Phase 8).
  public var knownModels: [String: [String]]

  /// Thresholds per decision-model id; `default` applies to ids without an entry.
  public var thresholdsByModel: [String: EscalationThresholds]

  // Voice.
  /// ISO 639-1, nil = detect.
  public var speechLanguage: String?
  public var speechMode: TranscriptionMode
  public var live: LiveTranscriptionSettings
  /// Keep the transcript editable in the panel instead of sending on release.
  public var editBeforeSend: Bool
  /// Fix misheard words (domains, app names) with a fast language model before sending.
  public var cleanTranscripts: Bool
  /// Model for that; nil uses the planner's model with short limits (`cleanupModel`).
  public var transcriptCleanup: ModelSettings?
  /// Questions that need no action ("Wie wird das Wetter morgen?") are answered in the panel,
  /// streamed, instead of being planned as a task.
  public var directAnswers: Bool
  /// Model for direct answers; nil uses the planner's model with web search (`answerModel`).
  public var answer: ModelSettings?
  /// Operate apps without bringing them forward: open_app and open_url start them in the
  /// background, unless it is the plan's last step (the user then wants to see the app).
  public var workInBackground: Bool

  // Privacy (§8.10).
  /// Bundle ids for which no screenshot and no AX text ever leaves the Mac.
  public var blockedApps: [String]
  public var sendScreenshots: Bool
  /// Save screenshots next to the decision log so the replay tool can resend them.
  public var logImages: Bool
  /// Attach a screenshot to the first plan (repairs always get one when `sendScreenshots`). Off by
  /// default: the element outline carries the plan, and the image costs ~0.2–2 s (Phase 7).
  public var planScreenshot: Bool
  /// Send a screenshot with every post-check to System 1, not only when the element tree is thin.
  public var postCheckScreenshot: Bool
  /// Reuse plans that succeeded for the same request in the same app, without a model call.
  public var planCache: Bool
  /// Learn from repairs and "merk dir …" requests; notes go into later prompts.
  public var memory: Bool

  // UI.
  public var showMindBadge: Bool
  public var language: String

  // Execution.
  public var maxStepsPerTask: Int
  public var maxRepairsPerTask: Int
  /// Initial delay before the next post-check.
  public var settleDelay: Double
  /// Maximum seconds spent polling a loading UI after an action.
  public var maxWaitSeconds: Double
  /// Max candidates sent to the decision model (≤ the model's limit).
  public var maxCandidates: Int

  public init(
    speech: ModelSettings = Self.defaultSpeech,
    speechCommit: ModelSettings? = nil,
    decision: ModelSettings = Self.defaultDecision,
    planner: ModelSettings? = Self.defaultPlanner,
    reasoning: ModelSettings = Self.defaultReasoning,
    reasoningDifficult: ModelSettings? = Self.defaultReasoningDifficult,
    offeredModels: [String: [String]] = Self.defaultOfferedModels,
    knownModels: [String: [String]] = [:],
    thresholdsByModel: [String: EscalationThresholds] = ["default": .startValues],
    speechLanguage: String? = "de",
    speechMode: TranscriptionMode = .clean,
    live: LiveTranscriptionSettings = LiveTranscriptionSettings(),
    editBeforeSend: Bool = false,
    cleanTranscripts: Bool = true,
    transcriptCleanup: ModelSettings? = nil,
    directAnswers: Bool = true,
    answer: ModelSettings? = nil,
    workInBackground: Bool = true,
    blockedApps: [String] = Self.defaultBlockedApps,
    sendScreenshots: Bool = true,
    logImages: Bool = false,
    planScreenshot: Bool = false,
    postCheckScreenshot: Bool = true,
    planCache: Bool = true,
    memory: Bool = true,
    showMindBadge: Bool = true,
    language: String = "de",
    maxStepsPerTask: Int = 40,
    maxRepairsPerTask: Int = 3,
    settleDelay: Double = 0.15,
    maxWaitSeconds: Double = 10,
    maxCandidates: Int = 60
  ) {
    self.speech = speech
    self.speechCommit = speechCommit
    self.decision = decision
    self.planner = planner
    self.reasoning = reasoning
    self.reasoningDifficult = reasoningDifficult
    self.offeredModels = offeredModels
    self.knownModels = knownModels
    self.thresholdsByModel = thresholdsByModel
    self.speechLanguage = speechLanguage
    self.speechMode = speechMode
    self.live = live
    self.editBeforeSend = editBeforeSend
    self.cleanTranscripts = cleanTranscripts
    self.transcriptCleanup = transcriptCleanup
    self.directAnswers = directAnswers
    self.answer = answer
    self.workInBackground = workInBackground
    self.blockedApps = blockedApps
    self.sendScreenshots = sendScreenshots
    self.logImages = logImages
    self.planScreenshot = planScreenshot
    self.postCheckScreenshot = postCheckScreenshot
    self.planCache = planCache
    self.memory = memory
    self.showMindBadge = showMindBadge
    self.language = language
    self.maxStepsPerTask = maxStepsPerTask
    self.maxRepairsPerTask = maxRepairsPerTask
    self.settleDelay = settleDelay
    self.maxWaitSeconds = maxWaitSeconds
    self.maxCandidates = maxCandidates
  }

  public func thresholds(forDecisionModel modelId: String) -> EscalationThresholds {
    thresholdsByModel[modelId] ?? thresholdsByModel["default"] ?? .startValues
  }

  // MARK: Defaults (values only; code never branches on them)

  public static let defaultSpeech = ModelSettings(
    provider: "cohere-fluidaudio", modelId: "2.0-nano", parameters: ["variant": "q8"])
  public static let defaultDecision = ModelSettings(
    provider: "typesafe", modelId: "jev-latest", endpoint: "https://api.typesafe.ai/v1/systemone",
    parameters: ["timeoutSeconds": "10"])
  public static let defaultReasoning = ModelSettings(
    provider: "anthropic", modelId: "claude-sonnet-5-5",
    endpoint: "https://api.anthropic.com/v1/messages",
    parameters: [
      "maxTokens": "8192", "timeoutSeconds": "90", "anthropicVersion": "2026-10-21", "effort": "medium",
      "betas": "server-side-fallback-2026-07-01", "fallbacks": "default",
    ])
  /// DeepSeek V4.1 Flash (1214) through OpenRouter on its fastest providers (Phase 7; plan bench
  /// 15.12.2026: median ~1 s against ~4.4 s for Sonnet, same fixture checks). Strict JSON schema,
  /// reasoning off. Risky requests, plans with an irreversible step and failures go to `reasoning`.
  /// The model that cleans dictated commands: `transcriptCleanup`, else the planner's model with
  /// limits for a one-line answer (no retries, a short timeout, no images). Nil when off.
  public var cleanupModel: ModelSettings? {
    guard cleanTranscripts else { return nil }
    if let transcriptCleanup { return transcriptCleanup }
    guard var model = planner else { return nil }
    model.parameters["maxTokens"] = "300"
    model.parameters["timeoutSeconds"] = "4"
    model.parameters["retries"] = "0"
    model.parameters["validationRetries"] = "0"
    model.parameters["images"] = "off"
    if ProviderCatalog.info(model.provider)?.api == .anthropicMessages {
      model.parameters["effort"] = "low"
    }
    return model
  }

  /// The model for direct answers: `answer`, else the planner's model with web search, a larger
  /// answer budget and no retries (a stream is not retried).
  public var answerModel: ModelSettings? {
    if let answer { return answer }
    guard var model = planner else { return nil }
    model.parameters["maxTokens"] = "1500"
    model.parameters["timeoutSeconds"] = "30"
    if model.provider == "openrouter" { model.parameters["webSearch"] = "true" }
    return model
  }

  public static let defaultPlanner = ModelSettings(
    provider: "openrouter", modelId: "deepseek/deepseek-v4.1-flash-1214",
    endpoint: "https://openrouter.ai/api/v1/chat/completions",
    parameters: [
      "maxTokens": "4096", "timeoutSeconds": "15", "reasoningEffort": "none", "retries": "1",
      "providerOrder": "fireworks/ultrafast,particle-ai/us/fast,modal/fast", "requireParameters": "true",
    ])
  public static let defaultReasoningDifficult = ModelSettings(
    provider: "anthropic", modelId: "claude-opus-5-5",
    endpoint: "https://api.anthropic.com/v1/messages",
    parameters: [
      "maxTokens": "16000", "timeoutSeconds": "180", "anthropicVersion": "2026-10-21", "effort": "high",
      "betas": "server-side-fallback-2026-07-01", "fallbacks": "default",
    ])
  public static let defaultOfferedModels: [String: [String]] = [
    "speech": ["cohere-fluidaudio:2.0-nano", "cohere-fluidaudio:2.0", "apple:speechanalyzer"],
    "decision": ["typesafe:jev-latest", "typesafe:jev-1.14.0", "typesafe:jev-1.13.0"],
    "planner": [
      "openrouter:deepseek/deepseek-v4.1-flash-1214", "openrouter:qwen/qwen3.8-27b", "cerebras:qwen-3.8-27b",
      "anthropic:claude-haiku-5-5", "anthropic:claude-sonnet-5-5",
    ],
    "reasoning": ["anthropic:claude-sonnet-5-5", "anthropic:claude-opus-5-5"],
  ]
  public static let defaultBlockedApps = [
    "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
    "com.apple.keychainaccess", "com.apple.Passwords",
  ]
}

extension ReflexSettings {
  private enum CodingKeys: String, CodingKey {
    case speech, speechCommit, decision, planner, reasoning, reasoningDifficult, offeredModels, knownModels
    case thresholdsByModel, speechLanguage, speechMode, live, editBeforeSend, cleanTranscripts, transcriptCleanup, directAnswers, answer, workInBackground, blockedApps
    case sendScreenshots, logImages, planScreenshot, postCheckScreenshot, planCache, memory, showMindBadge, language, maxStepsPerTask, maxRepairsPerTask
    case settleDelay, maxWaitSeconds, maxCandidates
  }

  /// Missing keys fall back to defaults, so a settings file from an older build still loads.
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = ReflexSettings()
    speech = try c.decodeIfPresent(ModelSettings.self, forKey: .speech) ?? d.speech
    speechCommit = try c.decodeIfPresent(ModelSettings.self, forKey: .speechCommit)
    decision = try c.decodeIfPresent(ModelSettings.self, forKey: .decision) ?? d.decision
    planner =
      c.contains(.planner) ? try c.decodeIfPresent(ModelSettings.self, forKey: .planner) : d.planner
    reasoning = try c.decodeIfPresent(ModelSettings.self, forKey: .reasoning) ?? d.reasoning
    reasoningDifficult =
      c.contains(.reasoningDifficult)
      ? try c.decodeIfPresent(ModelSettings.self, forKey: .reasoningDifficult) : d.reasoningDifficult
    offeredModels = try c.decodeIfPresent([String: [String]].self, forKey: .offeredModels) ?? d.offeredModels
    knownModels = try c.decodeIfPresent([String: [String]].self, forKey: .knownModels) ?? [:]
    // Roles added later get their offers even when an older file stored the dictionary.
    for (role, offers) in d.offeredModels where offeredModels[role] == nil { offeredModels[role] = offers }
    thresholdsByModel =
      try c.decodeIfPresent([String: EscalationThresholds].self, forKey: .thresholdsByModel)
      ?? d.thresholdsByModel
    speechLanguage =
      c.contains(.speechLanguage)
      ? try c.decodeIfPresent(String.self, forKey: .speechLanguage) : d.speechLanguage
    speechMode = try c.decodeIfPresent(TranscriptionMode.self, forKey: .speechMode) ?? d.speechMode
    live = try c.decodeIfPresent(LiveTranscriptionSettings.self, forKey: .live) ?? d.live
    editBeforeSend = try c.decodeIfPresent(Bool.self, forKey: .editBeforeSend) ?? d.editBeforeSend
    cleanTranscripts = try c.decodeIfPresent(Bool.self, forKey: .cleanTranscripts) ?? d.cleanTranscripts
    transcriptCleanup = try c.decodeIfPresent(ModelSettings.self, forKey: .transcriptCleanup)
    directAnswers = try c.decodeIfPresent(Bool.self, forKey: .directAnswers) ?? d.directAnswers
    answer = try c.decodeIfPresent(ModelSettings.self, forKey: .answer)
    workInBackground = try c.decodeIfPresent(Bool.self, forKey: .workInBackground) ?? d.workInBackground
    blockedApps = try c.decodeIfPresent([String].self, forKey: .blockedApps) ?? d.blockedApps
    sendScreenshots = try c.decodeIfPresent(Bool.self, forKey: .sendScreenshots) ?? d.sendScreenshots
    logImages = try c.decodeIfPresent(Bool.self, forKey: .logImages) ?? d.logImages
    planScreenshot = try c.decodeIfPresent(Bool.self, forKey: .planScreenshot) ?? d.planScreenshot
    postCheckScreenshot = try c.decodeIfPresent(Bool.self, forKey: .postCheckScreenshot) ?? d.postCheckScreenshot
    planCache = try c.decodeIfPresent(Bool.self, forKey: .planCache) ?? d.planCache
    memory = try c.decodeIfPresent(Bool.self, forKey: .memory) ?? d.memory
    showMindBadge = try c.decodeIfPresent(Bool.self, forKey: .showMindBadge) ?? d.showMindBadge
    language = try c.decodeIfPresent(String.self, forKey: .language) ?? d.language
    maxStepsPerTask = try c.decodeIfPresent(Int.self, forKey: .maxStepsPerTask) ?? d.maxStepsPerTask
    maxRepairsPerTask = try c.decodeIfPresent(Int.self, forKey: .maxRepairsPerTask) ?? d.maxRepairsPerTask
    settleDelay = try c.decodeIfPresent(Double.self, forKey: .settleDelay) ?? d.settleDelay
    maxWaitSeconds = try c.decodeIfPresent(Double.self, forKey: .maxWaitSeconds) ?? d.maxWaitSeconds
    maxCandidates = try c.decodeIfPresent(Int.self, forKey: .maxCandidates) ?? d.maxCandidates
  }
}

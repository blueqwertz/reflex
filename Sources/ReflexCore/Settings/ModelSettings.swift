import Foundation

/// One role's model: provider, model id, endpoint and free-form parameters. Changing the model id
/// of a known provider never needs a new build (HANDOFF §11 rule 3).
public struct ModelSettings: Codable, Sendable, Equatable {
  public var provider: String
  public var modelId: String
  public var endpoint: String?
  public var parameters: [String: String]

  public init(provider: String, modelId: String, endpoint: String? = nil, parameters: [String: String] = [:]) {
    self.provider = provider
    self.modelId = modelId
    self.endpoint = endpoint
    self.parameters = parameters
  }

  public func parameter(_ key: String) -> String? { parameters[key] }
  public func intParameter(_ key: String) -> Int? { parameters[key].flatMap(Int.init) }
  public func doubleParameter(_ key: String) -> Double? { parameters[key].flatMap(Double.init) }
}

/// Escalation thresholds (HANDOFF §6.4). Stored per decision-model id, because a different model
/// is calibrated differently (§11 rule 5).
public struct EscalationThresholds: Codable, Sendable, Equatable {
  /// Grounding choice confidence below this: try a box question, then System 2.
  public var groundingConfidence: Double
  /// Top-1 minus top-2 probability below this: ambiguous, System 2.
  public var groundingMargin: Double
  /// Precondition probability below this: wrong state, System 2.
  public var precondition: Double
  /// Risk probability above this: ask the user.
  public var risk: Double
  /// Postcondition probability at or above this: the step is done.
  public var postcondition: Double
  /// Attempts (incl. the first) before a failing postcondition escalates.
  public var maxAttempts: Int
  /// Anomaly probability above this: System 2.
  public var anomaly: Double
  /// Minimum box confidence to click a located box (Jev documents no recommendation yet).
  public var boxConfidence: Double
  /// How often a step may answer `wait` before it counts as a failed attempt.
  public var maxWaits: Int

  public init(
    groundingConfidence: Double = 0.85, groundingMargin: Double = 0.30, precondition: Double = 0.5,
    risk: Double = 0.5, postcondition: Double = 0.8, maxAttempts: Int = 2, anomaly: Double = 0.6,
    boxConfidence: Double = 0.6, maxWaits: Int = 3
  ) {
    self.groundingConfidence = groundingConfidence
    self.groundingMargin = groundingMargin
    self.precondition = precondition
    self.risk = risk
    self.postcondition = postcondition
    self.maxAttempts = maxAttempts
    self.anomaly = anomaly
    self.boxConfidence = boxConfidence
    self.maxWaits = maxWaits
  }

  public static let startValues = EscalationThresholds()
}

/// Parameters of the live transcription loop (VOICE.md), not hard-coded.
public struct LiveTranscriptionSettings: Codable, Sendable, Equatable {
  /// Seconds of silence that end an utterance.
  public var endSilence: Double
  /// Utterances with less speech than this are dropped.
  public var minSpeech: Double
  /// Seconds of new audio between partial updates.
  public var partialEvery: Double
  /// Force a commit when an utterance gets this long.
  public var maxSegment: Double
  /// On a forced commit, leave the last N seconds uncommitted.
  public var commitHoldback: Double
  /// Audio kept before speech starts.
  public var preroll: Double
  /// Share of wall time partial passes may use (Earshot throttle).
  public var partialBudget: Double

  public init(
    endSilence: Double = 1.0, minSpeech: Double = 0.25, partialEvery: Double = 0.3,
    maxSegment: Double = 20.0, commitHoldback: Double = 2.0, preroll: Double = 0.5,
    partialBudget: Double = 0.6
  ) {
    self.endSilence = endSilence
    self.minSpeech = minSpeech
    self.partialEvery = partialEvery
    self.maxSegment = maxSegment
    self.commitHoldback = commitHoldback
    self.preroll = preroll
    self.partialBudget = partialBudget
  }
}

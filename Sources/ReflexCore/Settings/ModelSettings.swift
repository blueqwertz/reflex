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
  /// Anomaly probability up to this is looked at once more, with a stricter question, before
  /// it escalates (Canvas: 0.66 for a course page that only lacked the expected heading).
  public var anomalyStrong: Double
  /// Minimum box confidence to click a located box (Jev documents no recommendation yet).
  public var boxConfidence: Double
  /// How often a step may answer `wait` before it counts as a failed attempt.
  public var maxWaits: Int
  /// System 1's own `next` = done at or above this probability also counts as done, as long as
  /// the postcondition is not a clear no (`postconditionNotNo`). A vague or compound
  /// postcondition ("tab with orf.at and the ORF start page visible") scored 0.55 while the page
  /// was plainly open and `next` said done with 0.93.
  public var nextDone: Double
  public var postconditionNotNo: Double
  /// The plain "step worked" question at or above this also counts as done, as long as the
  /// postcondition is not far below (`postconditionFloor`); so does `next` = done at
  /// `nextDoneStrong` or above.
  public var intentDone: Double
  public var nextDoneStrong: Double
  public var postconditionFloor: Double

  public init(
    groundingConfidence: Double = 0.85, groundingMargin: Double = 0.30, precondition: Double = 0.5,
    risk: Double = 0.5, postcondition: Double = 0.8, maxAttempts: Int = 2, anomaly: Double = 0.6,
    boxConfidence: Double = 0.6, maxWaits: Int = 3, nextDone: Double = 0.85, postconditionNotNo: Double = 0.45,
    intentDone: Double = 0.8, nextDoneStrong: Double = 0.9, postconditionFloor: Double = 0.15,
    anomalyStrong: Double = 0.85
  ) {
    self.anomalyStrong = anomalyStrong
    self.intentDone = intentDone
    self.nextDoneStrong = nextDoneStrong
    self.postconditionFloor = postconditionFloor
    self.nextDone = nextDone
    self.postconditionNotNo = postconditionNotNo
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

  enum CodingKeys: String, CodingKey {
    case groundingConfidence, groundingMargin, precondition, risk, postcondition, maxAttempts, anomaly
    case boxConfidence, maxWaits, nextDone, postconditionNotNo, intentDone, nextDoneStrong, postconditionFloor
    case anomalyStrong
  }

  /// Every field falls back to its start value, so stored settings decode after fields are added.
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = EscalationThresholds()
    groundingConfidence = try c.decodeIfPresent(Double.self, forKey: .groundingConfidence) ?? d.groundingConfidence
    groundingMargin = try c.decodeIfPresent(Double.self, forKey: .groundingMargin) ?? d.groundingMargin
    precondition = try c.decodeIfPresent(Double.self, forKey: .precondition) ?? d.precondition
    risk = try c.decodeIfPresent(Double.self, forKey: .risk) ?? d.risk
    postcondition = try c.decodeIfPresent(Double.self, forKey: .postcondition) ?? d.postcondition
    maxAttempts = try c.decodeIfPresent(Int.self, forKey: .maxAttempts) ?? d.maxAttempts
    anomaly = try c.decodeIfPresent(Double.self, forKey: .anomaly) ?? d.anomaly
    boxConfidence = try c.decodeIfPresent(Double.self, forKey: .boxConfidence) ?? d.boxConfidence
    maxWaits = try c.decodeIfPresent(Int.self, forKey: .maxWaits) ?? d.maxWaits
    nextDone = try c.decodeIfPresent(Double.self, forKey: .nextDone) ?? d.nextDone
    postconditionNotNo = try c.decodeIfPresent(Double.self, forKey: .postconditionNotNo) ?? d.postconditionNotNo
    intentDone = try c.decodeIfPresent(Double.self, forKey: .intentDone) ?? d.intentDone
    nextDoneStrong = try c.decodeIfPresent(Double.self, forKey: .nextDoneStrong) ?? d.nextDoneStrong
    postconditionFloor = try c.decodeIfPresent(Double.self, forKey: .postconditionFloor) ?? d.postconditionFloor
    anomalyStrong = try c.decodeIfPresent(Double.self, forKey: .anomalyStrong) ?? d.anomalyStrong
  }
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

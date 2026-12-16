import Foundation

/// Which provider and model serve a role. Logged with every decision (HANDOFF §11 rule 6).
public struct ModelDescriptor: Codable, Sendable, Equatable, Hashable {
  public var role: ModelRole
  public var provider: String
  public var modelId: String

  public init(role: ModelRole, provider: String, modelId: String) {
    self.role = role
    self.provider = provider
    self.modelId = modelId
  }
}

public enum ModelRole: String, Codable, Sendable, CaseIterable, Hashable {
  case speech
  case decision
  case reasoning
}

// MARK: - Speech

public struct SpeechCapabilities: Sendable, Equatable {
  /// ISO 639-1 codes; empty means "any".
  public var languages: [String]
  public var detectsLanguage: Bool
  public var wordTimestamps: Bool
  /// Rough seconds for one short utterance; the live loop uses it to pace partial updates.
  public var typicalLatency: Double
  public var runsLocally: Bool

  public init(languages: [String], detectsLanguage: Bool, wordTimestamps: Bool, typicalLatency: Double, runsLocally: Bool) {
    self.languages = languages
    self.detectsLanguage = detectsLanguage
    self.wordTimestamps = wordTimestamps
    self.typicalLatency = typicalLatency
    self.runsLocally = runsLocally
  }
}

/// Speech to text. 16 kHz mono Float32 samples in, text out.
public protocol SpeechToText: Sendable {
  var descriptor: ModelDescriptor { get }
  var capabilities: SpeechCapabilities { get }
  /// Loads/downloads what the model needs. Idempotent. `progress` is 0...1.
  func prepare(progress: (@Sendable (Double) -> Void)?) async throws
  func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> Transcript
}

/// Voice activity detection on fixed-size 16 kHz frames.
public protocol VoiceActivityDetector: AnyObject, Sendable {
  /// Samples per frame this detector judges.
  var frameSamples: Int { get }
  func reset() async
  func isSpeech(_ frame: [Float]) async throws -> Bool
}

// MARK: - Decision (System 1)

public struct DecisionCapabilities: Sendable, Equatable {
  public var questionKinds: Set<String>
  public var maxChoiceOptions: Int
  public var maxScoreLevels: Int
  public var supportsImages: Bool
  /// Image side length limits in pixels (inclusive).
  public var imageSideRange: ClosedRange<Int>

  public init(
    questionKinds: Set<String>, maxChoiceOptions: Int, maxScoreLevels: Int, supportsImages: Bool,
    imageSideRange: ClosedRange<Int>
  ) {
    self.questionKinds = questionKinds
    self.maxChoiceOptions = maxChoiceOptions
    self.maxScoreLevels = maxScoreLevels
    self.supportsImages = supportsImages
    self.imageSideRange = imageSideRange
  }

  public func supports(_ kind: QuestionKind) -> Bool { questionKinds.contains(kind.name) }
}

/// The fast decision model: one bundled call, typed answers with probabilities.
public protocol DecisionModel: Sendable {
  var descriptor: ModelDescriptor { get }
  var capabilities: DecisionCapabilities { get }
  func decide(_ request: DecisionRequest) async throws -> DecisionResult
}

// MARK: - Reasoning (System 2)

/// What System 2 sees when it plans.
public struct ReasoningContext: Sendable, Equatable {
  public var frontmostApp: String?
  public var windowTitle: String?
  public var runningApps: [String]
  /// A compact outline of the visible UI (candidate labels), may be empty.
  public var visibleElements: [String]
  public var screenshot: ImageAsset?
  public var locale: String
  public var now: Date
  /// Notes from earlier tasks (the agent's memory) that may apply to this request.
  public var memories: [String]
  /// Earlier requests of this conversation and what came of them, when the new request builds
  /// on them (`ContextCarry`); empty otherwise.
  public var earlier: [String]
  /// The element with keyboard focus as structured facts, apart from the page context above;
  /// nil when no focus was read (unknown, not empty). See `FocusedField`.
  public var focusedField: FocusedField?

  public init(
    frontmostApp: String? = nil, windowTitle: String? = nil, runningApps: [String] = [],
    visibleElements: [String] = [], screenshot: ImageAsset? = nil, locale: String = "de_DE",
    now: Date = Date(), memories: [String] = [], earlier: [String] = [], focusedField: FocusedField? = nil
  ) {
    self.memories = memories
    self.earlier = earlier
    self.focusedField = focusedField
    self.frontmostApp = frontmostApp
    self.windowTitle = windowTitle
    self.runningApps = runningApps
    self.visibleElements = visibleElements
    self.screenshot = screenshot
    self.locale = locale
    self.now = now
  }
}

/// Everything System 2 gets on an escalation.
public struct RepairRequest: Sendable, Equatable {
  public var userRequest: String
  public var plan: Plan
  public var currentStepId: String
  public var reason: EscalationReason
  /// Steps already done, in order.
  public var completedStepIds: [String]
  public var context: ReasoningContext
  /// The System 1 answers that led here, as readable lines.
  public var decisionSummary: [String]
  /// The more capable model may be used for hard repairs (HANDOFF §11).
  public var difficult: Bool
  /// Earlier failed tries on the current step, one line each, with their System 1 numbers.
  public var attempts: [String]

  public init(
    userRequest: String, plan: Plan, currentStepId: String, reason: EscalationReason,
    completedStepIds: [String], context: ReasoningContext, decisionSummary: [String],
    difficult: Bool = false, attempts: [String] = []
  ) {
    self.userRequest = userRequest
    self.plan = plan
    self.currentStepId = currentStepId
    self.reason = reason
    self.completedStepIds = completedStepIds
    self.context = context
    self.decisionSummary = decisionSummary
    self.difficult = difficult
    self.attempts = attempts
  }
}

/// A `generate` step: write text from what is on screen (summary, translation, reply draft).
public struct GenerationRequest: Sendable, Equatable {
  /// What to write ("Fasse den Artikel in drei Sätzen zusammen").
  public var instruction: String
  /// The user's whole request, for tone and purpose.
  public var userRequest: String
  public var app: String?
  public var windowTitle: String?
  /// Text read from the window (labels and values of its elements), in order.
  public var content: [String]
  public var screenshot: ImageAsset?
  public var locale: String

  public init(
    instruction: String, userRequest: String, app: String? = nil, windowTitle: String? = nil,
    content: [String] = [], screenshot: ImageAsset? = nil, locale: String = "de"
  ) {
    self.instruction = instruction
    self.userRequest = userRequest
    self.app = app
    self.windowTitle = windowTitle
    self.content = content
    self.screenshot = screenshot
    self.locale = locale
  }
}

public enum GenerationError: Error, Equatable {
  case unsupported
}

public protocol ReasoningModel: Sendable {
  var descriptor: ModelDescriptor { get }
  func plan(request: String, context: ReasoningContext) async throws -> Plan
  func repair(_ request: RepairRequest) async throws -> PlanPatch
  /// Writes the text a `generate` step asks for. Returns only the text to insert.
  func generate(_ request: GenerationRequest) async throws -> String
  func readCalendar(_ request: CalendarReadRequest) async throws -> CalendarReadReply
  /// The next shell command of a `terminal` step, or done with a summary.
  func nextTerminalMove(_ request: TerminalRequest) async throws -> TerminalMove
  /// Opens the connection ahead of the first call (panel opened, Phase 7). Best effort.
  func warmUp() async
}

extension ReasoningModel {
  public func warmUp() async {}
  public func generate(_ request: GenerationRequest) async throws -> String { throw GenerationError.unsupported }
  public func readCalendar(_ request: CalendarReadRequest) async throws -> CalendarReadReply { throw GenerationError.unsupported }
  public func nextTerminalMove(_ request: TerminalRequest) async throws -> TerminalMove { throw TerminalError.unsupported }
}

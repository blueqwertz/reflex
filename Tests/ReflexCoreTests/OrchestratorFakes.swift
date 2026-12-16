import AIComputerDriverKit
import Foundation

@testable import ReflexCore

// Fakes for the orchestrator's ports. Everything is scripted; nothing touches a real app.

let notesApp = AppRef(pid: 400, bundleId: "com.apple.Notes", name: "Notizen")

func notesSnapshot(_ id: String = "s1", extra: [DriverElement] = []) -> DriverSnapshotResult {
  DriverSnapshotResult(
    snapshotId: id, target: DriverTarget(pid: 400, windowId: 11), windowTitle: "Notizen",
    elements: [
      DriverElement(index: 0, role: "AXWindow", label: "Notizen"),
      DriverElement(
        index: 1, parentIndex: 0, role: "AXButton", label: "Neue Notiz",
        frame: DriverRect(x: 800, y: 32, width: 24, height: 24), actions: ["Press"]),
      DriverElement(
        index: 2, parentIndex: 0, role: "AXTextArea", value: "",
        frame: DriverRect(x: 300, y: 80, width: 600, height: 500), settableAttributes: ["Value"]),
      DriverElement(index: 3, parentIndex: 0, role: "AXStaticText", value: "iCloud"),
    ] + extra)
}

/// Minimal candidate builder for these tests (the real one is tested in PerceptionTests).
struct SimpleCandidates: CandidateBuilding {
  func build(from snapshot: DriverSnapshotResult, target: TargetSpec?, excludingPid: Int?, limit: Int) -> CandidateSet {
    let c = snapshot.elements.filter { ["AXButton", "AXTextArea"].contains($0.role) }.map {
      Candidate(id: "e\($0.index)", element: $0, label: "\($0.role) '\($0.label ?? "")'", score: 0)
    }
    return CandidateSet(candidates: Array(c.prefix(limit)), interactiveCount: c.count)
  }

  func outline(of snapshot: DriverSnapshotResult, excludingPid: Int?, limit: Int) -> [String] {
    snapshot.elements.prefix(limit).map { "\($0.role) \($0.label ?? $0.value ?? "")" }
  }
}

actor FakePerceiver: Perceiver {
  var app: AppRef? = notesApp
  var blocked = false
  var screenshot: Screenshot?
  private(set) var observations = 0
  private var snapshotCounter = 0
  private var draftValues: [String] = []
  func setApp(_ newApp: AppRef) { app = newApp }
  private var search = false
  func simulateSearch() { search = true }
  func simulateDraft(_ values: [String]) { draftValues = values }

  init(blocked: Bool = false, screenshot: Screenshot? = nil) {
    self.blocked = blocked
    self.screenshot = screenshot
  }

  func frontmostApp() async -> AppRef? { app }
  func runningAppNames() async -> [String] { ["Finder", "Notizen"] }

  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    observations += 1
    snapshotCounter += 1
    if blocked { return AppObservation(app: app, blocked: true) }
    var snapshot = notesSnapshot("s\(snapshotCounter)")
    if search {
      snapshot.elements[2] = DriverElement(index: 2, role: "AXTextArea", label: "Search",
        value: observations > 1 ? "Blue Moon" : nil, focused: true, expanded: observations == 3)
      if observations == 3 {
        snapshot.elements.append(DriverElement(index: 4, role: "AXButton",
          label: "View all results for ‘Blue Moon’", actions: ["Press"]))
      }
    }
    if !draftValues.isEmpty {
      snapshot.elements[2].value = draftValues.count > 1 ? draftValues.removeFirst() : draftValues[0]
      snapshot.elements[2].identifier = "ChatBar_ComposerTextView"
      snapshot.elements[0].frame = DriverRect(x: 0, y: 0, width: 900, height: 800)
      snapshot.elements.append(DriverElement(index: 4, role: "AXButton", label: "Lion",
        frame: DriverRect(x: 400, y: 20, width: 120, height: 24)))
      snapshot.elements.append(DriverElement(index: 5, role: "AXGroup", label: "\u{200E}Messages in chat with Lion"))
      snapshot.elements.append(DriverElement(index: 6, role: "AXGroup", label: "\u{200E}List of chats"))
      snapshot.elements.append(DriverElement(index: 7, parentIndex: 6, role: "AXStaticText", label: "Lion",
        frame: DriverRect(x: 10, y: 160, width: 250, height: 60)))
    }
    return AppObservation(
      app: app, windowId: 11, windowTitle: "Notizen", snapshot: snapshot,
      screenshot: includeScreenshot ? screenshot : nil)
  }
}

actor FakeActuator: Actuator {
  private(set) var commands: [ActionCommand] = []
  private var errors: [ActuationError?]

  init(errors: [ActuationError?] = []) {
    self.errors = errors
  }

  func execute(_ command: ActionCommand) async throws -> ActionReport {
    commands.append(command)
    if !errors.isEmpty, let error = errors.removeFirst() { throw error }
    if command.action.kind == .openApp {
      if command.action.bundleId == SearchPolicy.bundleId {
        return ActionReport(route: "workspace", dispatched: true, app: AppRef(pid: 400, bundleId: SearchPolicy.bundleId, name: "Spotify"))
      }
      let app = command.action.bundleId == "net.whatsapp.WhatsApp"
        ? AppRef(pid: 400, bundleId: command.action.bundleId, name: "WhatsApp") : notesApp
      return ActionReport(route: "workspace", dispatched: true, app: app)
    }
    return ActionReport(route: "axAction", dispatched: true)
  }
}

/// Answers by question id. `post` is consulted per post-check call (cycling on the last).
actor ScriptedDecision: DecisionModel {
  nonisolated let descriptor = ModelDescriptor(role: .decision, provider: "fake", modelId: "fake-jev")
  nonisolated let capabilities: DecisionCapabilities

  var grounding: Answer = .choice(choice: "e1", confidence: 0.97, probabilities: ["e1": 0.97, "e2": 0.02, "none": 0.01])
  var risk = 0.05
  var precondition = 0.95
  /// Consumed one per pre-check before falling back to `grounding` / `precondition`.
  var groundings: [Answer] = []
  var preconditions: [Double] = []
  var box: Answer?
  var readCalendar = 0.0
  var handAnswers: [Answer] = []
  /// "Whole objective reached?" answers for step-by-step turns; the last one repeats.
  var reachedAnswers: [Double] = [0.95]
  var difficulty: Answer = .score(score: 0.06, confidence: 0.95, probabilities: [0: 0.94, 1: 0.06])
  var post: [(postcondition: Double, anomaly: Double, next: String)] = [(0.95, 0.02, "done")]
  private(set) var requests: [DecisionRequest] = []
  private var postIndex = 0
  private var postDelay: Duration = .zero

  init(supportsImages: Bool = false) {
    capabilities = DecisionCapabilities(
      questionKinds: supportsImages ? ["choice", "score", "yesNo", "box"] : ["choice", "score", "yesNo"],
      maxChoiceOptions: 255, maxScoreLevels: 10, supportsImages: supportsImages, imageSideRange: 280...1568)
  }

  private var frames: [[String: Answer]] = []
  func set(frames: [[String: Answer]]) { self.frames = frames }
  func set(grounding: Answer) { self.grounding = grounding }
  func set(risk: Double) { self.risk = risk }
  func set(precondition: Double) { self.precondition = precondition }
  func set(groundings: [Answer], preconditions: [Double]) {
    self.groundings = groundings
    self.preconditions = preconditions
  }
  func set(box: Answer?) { self.box = box }
  func set(hand: [Answer], difficulty: Answer? = nil) {
    handAnswers = hand
    if let difficulty { self.difficulty = difficulty }
  }
  func set(readCalendar: Double) { self.readCalendar = readCalendar }
  func set(reached: [Double]) { reachedAnswers = reached }
  func set(postDelay: Duration) { self.postDelay = postDelay }
  func set(post: [(Double, Double, String)]) { self.post = post.map { ($0.0, $0.1, $0.2) } }

  func decide(_ request: DecisionRequest) async throws -> DecisionResult {
    requests.append(request)
    var answers: [String: Answer] = frames.isEmpty ? [:] : (frames.count == 1 ? frames[0] : frames.removeFirst())
    let ids = Set(request.questions.map(\.id))
    for id in ["recipient", "content"] where ids.contains(id) { answers[id] = .yesNo(probability: 0.99) }
    if ids.contains(HandRouting.choiceID), !handAnswers.isEmpty { answers[HandRouting.choiceID] = handAnswers.removeFirst() }
    if ids.contains(HandRouting.difficultyID) { answers[HandRouting.difficultyID] = difficulty }
    if ids.contains(HandRouting.reachedID) {
      let value = reachedAnswers.count > 1 ? reachedAnswers.removeFirst() : (reachedAnswers.first ?? 0.95)
      answers[HandRouting.reachedID] = .yesNo(probability: value)
    }
    if ids.contains(CalendarRead.questionID) { answers[CalendarRead.questionID] = .yesNo(probability: readCalendar) }
    if ids.contains(StateComposer.QuestionID.grounding) {
      answers[StateComposer.QuestionID.grounding] = groundings.isEmpty ? grounding : groundings.removeFirst()
    }
    if ids.contains(StateComposer.QuestionID.risk) { answers[StateComposer.QuestionID.risk] = .yesNo(probability: risk) }
    if ids.contains(StateComposer.QuestionID.precondition) {
      answers[StateComposer.QuestionID.precondition] = .yesNo(
        probability: preconditions.isEmpty ? precondition : preconditions.removeFirst())
    }
    if ids.contains(StateComposer.QuestionID.box), let box { answers[StateComposer.QuestionID.box] = box }
    if ids.contains(StateComposer.QuestionID.postcondition) {
      if postDelay > .zero { try await Task.sleep(for: postDelay) }
      let p = post[min(postIndex, post.count - 1)]
      postIndex += 1
      answers[StateComposer.QuestionID.postcondition] = .yesNo(probability: p.postcondition)
      answers[StateComposer.QuestionID.anomaly] = .yesNo(probability: p.anomaly)
      answers[StateComposer.QuestionID.next] = .choice(choice: p.next, confidence: 0.9, probabilities: [p.next: 0.9])
    }
    return DecisionResult(answers: answers, answeredBy: "fake-jev-1", usage: DecisionUsage(inputTokens: 10, outputTokens: 1), latency: .milliseconds(5))
  }
}

actor FakeReasoning: ReasoningModel {
  nonisolated let descriptor: ModelDescriptor
  var planToReturn: Plan?
  var patches: [PlanPatch]
  private(set) var repairRequests: [RepairRequest] = []
  private(set) var planContexts: [ReasoningContext] = []
  private(set) var generationRequests: [GenerationRequest] = []
  private(set) var calendarRequests: [CalendarReadRequest] = []
  var calendarReplies: [CalendarReadReply] = []
  var generatedText = "Kurz: Österreich will wieder Strom exportieren."
  var terminalMoves: [TerminalMove] = []
  private(set) var terminalRequests: [TerminalRequest] = []

  func set(terminalMoves: [TerminalMove]) { self.terminalMoves = terminalMoves }
  func set(generated: String) { generatedText = generated }
  func set(calendarReplies: [CalendarReadReply]) { self.calendarReplies = calendarReplies }

  func readCalendar(_ request: CalendarReadRequest) async throws -> CalendarReadReply {
    calendarRequests.append(request)
    guard !calendarReplies.isEmpty else { throw GenerationError.unsupported }
    return calendarReplies.removeFirst()
  }

  func nextTerminalMove(_ request: TerminalRequest) async throws -> TerminalMove {
    terminalRequests.append(request)
    guard !terminalMoves.isEmpty else { return TerminalMove(purpose: "", summary: "nichts mehr") }
    return terminalMoves.removeFirst()
  }

  init(plan: Plan? = nil, patches: [PlanPatch] = [], modelId: String = "fake-claude") {
    descriptor = ModelDescriptor(role: .reasoning, provider: "fake", modelId: modelId)
    planToReturn = plan
    self.patches = patches
  }

  func plan(request: String, context: ReasoningContext) async throws -> Plan {
    planContexts.append(context)
    guard let planToReturn else { throw ProviderTestError.noPlan }
    return planToReturn
  }

  func generate(_ request: GenerationRequest) async throws -> String {
    generationRequests.append(request)
    return generatedText
  }

  func repair(_ request: RepairRequest) async throws -> PlanPatch {
    repairRequests.append(request)
    guard !patches.isEmpty else { return PlanPatch(decision: .abort, reason: "no more patches") }
    return patches.removeFirst()
  }
}

enum ProviderTestError: Error { case noPlan }

actor RecordingPresenter: AgentPresenter {
  private(set) var statuses: [AgentStatus] = []
  private(set) var prompts: [String] = []
  private(set) var points: [(DriverPoint, Bool)] = []
  private(set) var answers: [String] = []

  func showAnswer(_ text: String) async { answers.append(text) }
  var confirmAnswer = true

  init(confirm: Bool = true) { confirmAnswer = confirm }

  func update(_ status: AgentStatus) async { statuses.append(status) }
  func confirm(_ prompt: String) async -> Bool {
    prompts.append(prompt)
    return confirmAnswer
  }
  func pointAt(_ point: DriverPoint, click: Bool, windowId: Int?) async { points.append((point, click)) }
  var clicks: Int { points.filter(\.1).count }
}

func pressNewNote(id: String = "s1", risk: Risk = .reversible) -> Step {
  Step(
    id: id, intent: "Neue Notiz anlegen", action: Action(kind: .press),
    target: TargetSpec(description: "Knopf „Neue Notiz“", roleHint: "AXButton", textHints: ["Neue Notiz"]),
    postcondition: "Eine neue, leere Notiz ist geöffnet.", risk: risk)
}

func typeText(id: String = "s2") -> Step {
  Step(
    id: id, intent: "Text eingeben", action: Action(kind: .type, text: "Milch"),
    target: TargetSpec(description: "Textbereich der Notiz", roleHint: "AXTextArea"),
    postcondition: "Die Notiz enthält „Milch“.")
}

struct Harness {
  let perceiver: FakePerceiver
  let actuator: FakeActuator
  let decision: ScriptedDecision
  let reasoning: FakeReasoning?
  let presenter: RecordingPresenter
  let orchestrator: Orchestrator

  init(
    perceiver: FakePerceiver = FakePerceiver(), actuator: FakeActuator = FakeActuator(),
    decision: ScriptedDecision = ScriptedDecision(), reasoning: FakeReasoning? = nil,
    difficultReasoning: FakeReasoning? = nil,
    presenter: RecordingPresenter = RecordingPresenter(), settings: ReflexSettings = ReflexSettings(),
    log: DecisionLog? = nil, planner: (any ReasoningModel)? = nil, planCache: PlanCache? = nil,
    memory: AgentMemory? = nil, shell: (any ShellRunning)? = nil,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }
  ) {
    self.perceiver = perceiver
    self.actuator = actuator
    self.decision = decision
    self.reasoning = reasoning
    self.presenter = presenter
    orchestrator = Orchestrator(
      dependencies: Orchestrator.Dependencies(
        perceiver: perceiver, candidates: SimpleCandidates(), actuator: actuator, decision: decision,
        reasoning: reasoning, difficultReasoning: difficultReasoning, presenter: presenter, log: log,
        ownPid: 1, planner: planner, planCache: planCache, memory: memory, shell: shell,
        terminalDirectory: { "/Users/test/Downloads" }),
      settings: settings, sleep: sleep)
  }
}

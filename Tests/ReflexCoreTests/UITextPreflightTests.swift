import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// One Notizen window whose text area (index 2, labelled "Notiz") already holds `value`.
/// `twin` adds a second text area with the same label and frame (ambiguous field); `sparse`
/// leaves only the window and its title-bar controls.
actor PreflightPerceiver: Perceiver {
  private let value: String?
  private let twin: Bool
  private let sparse: Bool
  private let screenshot: Screenshot?
  private(set) var observations = 0

  init(value: String? = nil, twin: Bool = false, sparse: Bool = false, screenshot: Screenshot? = nil) {
    self.value = value
    self.twin = twin
    self.sparse = sparse
    self.screenshot = screenshot
  }

  func frontmostApp() async -> AppRef? { notesApp }
  func runningAppNames() async -> [String] { ["Notizen"] }

  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    observations += 1
    var snapshot = notesSnapshot("p\(observations)")
    if sparse {
      snapshot.elements = [DriverElement(index: 0, role: "AXWindow", label: "Notizen")]
      for subrole in ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"] {
        snapshot.elements.append(DriverElement(index: snapshot.elements.count, parentIndex: 0,
          role: "AXButton", subrole: subrole))
      }
    } else {
      snapshot.elements[2].label = "Notiz"
      snapshot.elements[2].value = value
      if twin {
        var copy = snapshot.elements[2]
        copy.index = 4
        snapshot.elements.append(copy)
      }
    }
    return AppObservation(
      app: app, windowId: 11, windowTitle: "Notizen", snapshot: snapshot,
      screenshot: includeScreenshot ? screenshot : nil)
  }
}

private func makeOrchestrator(
  perceiver: PreflightPerceiver, decision: ScriptedDecision, actuator: FakeActuator
) -> Orchestrator {
  Orchestrator(
    dependencies: Orchestrator.Dependencies(
      perceiver: perceiver, candidates: SimpleCandidates(), actuator: actuator, decision: decision,
      reasoning: nil, difficultReasoning: nil, presenter: RecordingPresenter(), log: nil,
      ownPid: 1, planner: nil, planCache: nil, memory: nil, shell: nil,
      terminalDirectory: { "/Users/test/Downloads" }),
    settings: ReflexSettings(), sleep: { _ in })
}

private func textAreaGrounding() -> Answer {
  .choice(choice: "e2", confidence: 0.97, probabilities: ["e2": 0.97, "e1": 0.02, "none": 0.01])
}

private func searchField(_ text: String, id: String = "type") -> Step {
  Step(
    id: id, intent: "Suche eingeben", action: .type(text),
    target: TargetSpec(description: "Textbereich der Notiz", roleHint: "AXTextArea"),
    postcondition: "Search results for \(text) are shown")
}

private let shot = Screenshot(
  image: ImageAsset(ref: "screenshot-1", data: Data([1]), format: .jpeg, pixelWidth: 1000, pixelHeight: 800),
  frame: DriverRect(x: 100, y: 100, width: 1000, height: 800))

@Suite struct UITextPreflightTests {
  @Test func typeIsSkippedWhenTheFieldAlreadyHoldsTheExactText() async {
    let decision = ScriptedDecision()
    await decision.set(grounding: textAreaGrounding())
    let actuator = FakeActuator()
    let orchestrator = makeOrchestrator(perceiver: PreflightPerceiver(value: "Milch"), decision: decision, actuator: actuator)
    let result = await orchestrator.run(plan: Plan(goal: "Milch", steps: [typeText()]), request: "Milch eintragen")
    #expect(result.outcome == .succeeded)
    #expect(await actuator.commands.isEmpty)
    #expect(result.stats.escalations.isEmpty)
  }

  @Test func typeIsStillWrittenWhenTheFieldDiffers() async {
    let decision = ScriptedDecision()
    await decision.set(grounding: textAreaGrounding())
    let actuator = FakeActuator()
    let orchestrator = makeOrchestrator(perceiver: PreflightPerceiver(value: "Mil"), decision: decision, actuator: actuator)
    _ = await orchestrator.run(plan: Plan(goal: "Milch", steps: [typeText()]), request: "Milch eintragen")
    let commands = await actuator.commands
    #expect(commands.first?.action.kind == .type)
    #expect(commands.first?.action.text == "Milch")
  }

  @Test func submitTextIsNeverSkipped() async {
    let decision = ScriptedDecision()
    await decision.set(grounding: textAreaGrounding())
    let actuator = FakeActuator()
    let orchestrator = makeOrchestrator(
      perceiver: PreflightPerceiver(value: "Milch\n"), decision: decision, actuator: actuator)
    let step = Step(
      id: "send", intent: "Milch absenden", action: .type("Milch\n"),
      target: TargetSpec(description: "Textbereich der Notiz", roleHint: "AXTextArea"),
      postcondition: "Die Notiz enthält „Milch“.")
    _ = await orchestrator.run(plan: Plan(goal: "Milch", steps: [step]), request: "Milch absenden")
    let commands = await actuator.commands
    #expect(commands.first?.action.kind == .type)
  }

  @Test func ambiguousFieldIsNotSkipped() async {
    let decision = ScriptedDecision()
    await decision.set(grounding: textAreaGrounding())
    let actuator = FakeActuator()
    let orchestrator = makeOrchestrator(
      perceiver: PreflightPerceiver(value: "Milch", twin: true), decision: decision, actuator: actuator)
    _ = await orchestrator.run(plan: Plan(goal: "Milch", steps: [typeText()]), request: "Milch eintragen")
    #expect(await actuator.commands.first?.action.kind == .type)
  }

  @Test func existingQueryAndConfirmedResultsNeedNoInput() async {
    let decision = ScriptedDecision()
    await decision.set(grounding: textAreaGrounding())
    await decision.set(frames: [[:], ["full_results": .yesNo(probability: 1)]])
    let actuator = FakeActuator()
    let orchestrator = makeOrchestrator(
      perceiver: PreflightPerceiver(value: "Blue Moon"), decision: decision, actuator: actuator)
    let result = await orchestrator.run(
      plan: Plan(goal: "Suche", steps: [searchField("Blue Moon")]), request: "Suche nach Blue Moon")
    #expect(result.outcome == .succeeded)
    #expect(await actuator.commands.isEmpty)
  }

  @Test func skippedSearchKeepsPendingSearchForTheFollowingStep() async {
    let decision = ScriptedDecision()
    await decision.set(grounding: textAreaGrounding())
    let actuator = FakeActuator()
    let orchestrator = makeOrchestrator(
      perceiver: PreflightPerceiver(value: "Blue Moon"), decision: decision, actuator: actuator)
    // The query is already in the field: nothing is typed again, and the unconfirmed search
    // still blocks the unrelated press that follows until a results check confirms it.
    let result = await orchestrator.run(
      plan: Plan(goal: "Suche", steps: [searchField("Blue Moon"), pressNewNote(risk: .none)]),
      request: "Suche nach Blue Moon")
    #expect(await actuator.commands.isEmpty)
    guard case .failed = result.outcome else {
      Issue.record("expected the pending search to stop the press, got \(result.outcome)")
      return
    }
    #expect(!result.stats.succeeded)
  }

  @Test func sparseTreeWithRejectedBoxIsObservedAgainOnce() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(grounding: .choice(choice: "none", confidence: 1, probabilities: ["none": 1]))
    await decision.set(box: nil)
    let actuator = FakeActuator()
    let perceiver = PreflightPerceiver(sparse: true, screenshot: shot)
    let orchestrator = makeOrchestrator(perceiver: perceiver, decision: decision, actuator: actuator)
    let result = await orchestrator.run(plan: Plan(goal: "Neu", steps: [pressNewNote(risk: .none)]), request: "Neue Notiz")
    #expect(result.outcome != .succeeded)
    #expect(await actuator.commands.isEmpty)
    let boxRequests = await decision.requests.filter { request in
      request.questions.contains { $0.id == StateComposer.QuestionID.box }
    }
    // One grounding attempt, one retry after a fresh observation, then escalation.
    #expect(boxRequests.count == 2)
    #expect(await perceiver.observations >= 2)
  }
}

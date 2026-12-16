import AIComputerDriverKit
import Testing
@testable import ReflexCore

struct SearchInteractionTests {
  @Test func literalQueryNeedsIndependentTypingEvidenceAtModerateConfidence() {
    var field = DriverElement(index: 3, role: "AXComboBox", label: "Search library")
    field.focused = true
    let typing = Step(id: "type", intent: "Search", action: .type("{{hand_text}}"),
      target: TargetSpec(description: "Search library", roleHint: field.role), postcondition: "Results")
    #expect(SearchInteraction.acceptsLiteralQuery(probability: 0.82, field: field, approvedTyping: typing))
    #expect(!SearchInteraction.acceptsLiteralQuery(probability: 0.82, field: field, approvedTyping: nil))
    field.label = "Search archive"
    #expect(!SearchInteraction.acceptsLiteralQuery(probability: 0.82, field: field, approvedTyping: typing))
    field.value = "existing"
    #expect(!SearchInteraction.acceptsLiteralQuery(probability: 1, field: field, approvedTyping: nil))
  }

  @Test func unquotedQueryIsAnOptionForSearchComboboxes() {
    let request = "starte spotify und spiele bob marley ab"
    #expect(SearchInteraction.literal(in: request) == "bob marley")
    #expect(SearchInteraction.literal(in: "Open catalog and search for Blue Moon") == "Blue Moon")
    #expect(SearchInteraction.literal(in: "Suche nach Musik und kaufe sie") == nil)
    let field = DriverElement(index: 1, role: "AXComboBox", label: "Search catalog")
    let candidate = Candidate(id: "e1", element: field, label: "Search catalog", score: 1)
    let hand = HandRouting(step: Step(id: "hand", intent: request, action: Action(kind: .delegate), postcondition: "-"),
      observation: AppObservation(app: notesApp), candidates: CandidateSet(candidates: [candidate], interactiveCount: 1),
      apps: [], earlier: [], capabilities: ScriptedDecision().capabilities, initial: false, loop: true)
    #expect(hand.actions.contains { $0.action.text == "bob marley" && $0.expectsResults })
  }

  @Test func exactResultButtonIsUsedOnceBeforeContinuing() async {
    let h = Harness()
    await h.perceiver.simulateSearch()
    await h.decision.set(grounding: .choice(choice: "e2", confidence: 1, probabilities: ["e2": 1]))
    await h.decision.set(frames: [[:], [:], ["full_results": .yesNo(probability: 0)], ["full_results": .yesNo(probability: 1)]])
    let steps = [
      Step(id: "type", intent: "Search", action: .type("Blue Moon"), target: TargetSpec(description: "Search"), postcondition: "Query entered"),
      Step(id: "wait", intent: "Wait for results", action: Action(kind: .wait, seconds: 2), postcondition: "Search results for Blue Moon")
    ]
    let result = await h.orchestrator.run(plan: Plan(goal: "Search", steps: steps), request: "Search for Blue Moon")
    #expect(result.stats.succeeded)
    let commands = await h.actuator.commands
    #expect(commands.map(\.action.kind) == [.type, .press])
    guard case .element(_, let button) = commands.last?.target else { Issue.record("Missing result control"); return }
    #expect(button.index == 4)
    #expect(result.stats.escalations.isEmpty)
  }

  @Test func unmetWaitCannotAuthorizeTheNextAction() async {
    let h = Harness()
    await h.decision.set(post: [(0.01, 0.02, "escalate")])
    let wait = Step(id: "w", intent: "Wait", action: Action(kind: .wait, seconds: 5), postcondition: "Document available")
    let result = await h.orchestrator.run(plan: Plan(goal: "Open", steps: [wait, pressNewNote()]), request: "Open")
    #expect(!result.stats.succeeded)
    #expect(await h.actuator.commands.isEmpty)
    #expect(result.stats.stepsDone == 0)
  }

  @Test func generationHasDistinctStatus() async {
    let h = Harness(reasoning: FakeReasoning())
    let step = Step(id: "g", intent: "Zusammenfassung", action: Action(kind: .generate, text: "Summarize", value: "draft"), postcondition: "Text")
    _ = await h.orchestrator.run(plan: Plan(goal: "Text", steps: [step]), request: "Text")
    let statuses = await h.presenter.statuses
    #expect(statuses.contains { $0.phase == .composing && StatusDot($0) == .composing && $0.mind == .system2 })
    #expect(!statuses.contains { $0.phase == .planning })
    #expect(StatusText(language: "de").composing == "Verfasse…")
  }
}

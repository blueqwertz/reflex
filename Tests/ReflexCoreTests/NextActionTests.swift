import Testing
@testable import ReflexCore

struct NextActionTests {
  @Test func hardRatingDoesNotForcePlanForNamedAppThenVisibleControl() async {
    let brain = FakeReasoning()
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: [
      .choice(choice: "a0", confidence: 0.63, probabilities: ["a0": 0.64, "needs_plan": 0.23, "a4": 0.13]),
      .choice(choice: "a5", confidence: 0.98, probabilities: ["a5": 0.98, "needs_plan": 0.02])
    ], difficulty: .score(score: 1.55, confidence: 0.31, probabilities: [0: 0.15, 1: 0.15, 2: 0.7]))
    await h.decision.set(reached: [0.05, 0.99])
    let result = await h.orchestrator.run(request: "Notizen neue Notiz anlegen")
    #expect(result.stats.succeeded)
    #expect(await h.actuator.commands.map(\.action.kind) == [.openApp, .press])
    #expect(result.stats.reasoningCalls == 0)
    #expect(await brain.planContexts.isEmpty)
  }

  @Test func uncertainAfterLaunchLooksAgainWithoutRepeatingLaunch() async {
    let brain = FakeReasoning()
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: ["a0", "needs_plan", "a5"].map {
      .choice(choice: $0, confidence: 1, probabilities: [$0: 1])
    })
    await h.decision.set(reached: [0.01, 0.01, 0.99])
    await h.decision.set(frames: [["hand_loading": .yesNo(probability: 0.98)]])
    let result = await h.orchestrator.run(request: "Öffne Notizen und erstelle eine Notiz")
    #expect(result.stats.succeeded)
    #expect(await h.actuator.commands.map(\.action.kind) == [.openApp, .press])
    #expect(await brain.planContexts.isEmpty)
  }

  @Test func explicitFirstClauseOverlapsPlanningWithoutDoubleOpen() async {
    let actuator = FakeActuator()
    let decision = ScriptedDecision()
    await decision.set(hand: [.choice(choice: "needs_plan", confidence: 1, probabilities: ["needs_plan": 1])])
    let launch = Step(id: "first", intent: "Notizen öffnen", action: Action(kind: .openApp, appName: "Notizen"),
      postcondition: "Notizen offen")
    let brain = FakeReasoning(plan: Plan(goal: "Notiz", steps: [launch, pressNewNote()]))
    let perceiver = FakePerceiver()
    await perceiver.setApp(AppRef(pid: 123, bundleId: "org.example", name: "Preview"))
    let agent = Orchestrator(dependencies: .init(perceiver: perceiver, candidates: SimpleCandidates(),
      actuator: actuator, decision: decision, reasoning: brain, presenter: RecordingPresenter(),
      appInstalled: { $0 == "Notizen" }), settings: ReflexSettings(), sleep: { _ in })
    let result = await agent.run(request: "Öffne Notizen und erstelle eine Notiz")
    #expect(result.stats.succeeded)
    #expect(await actuator.commands.map(\.action.kind) == [.openApp, .press])
    #expect(result.stats.reasoningCalls == 1)
  }
}

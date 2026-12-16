import Testing
@testable import ReflexCore

struct PlanCoverageTests {
  private func launch(_ name: String) -> Step {
    Step(id: name, intent: name, action: Action(kind: .openApp, appName: name), postcondition: "Window open")
  }

  @Test func launchIsNotTheWholeObjective() {
    let plan = Plan(goal: "Open Music and play an artist", steps: [launch("Music")])
    #expect(PlanCoverage.missingObjective(in: plan, request: "music öffnen und Bob Marley spielen") == "Bob Marley spielen")
    #expect(PlanCoverage.missingObjective(in: plan, request: "Open Music and play an artist") == "play an artist")
    #expect(PlanCoverage.missingObjective(in: plan, request: "Open Music") == nil)
    let pair = Plan(goal: "Two windows", steps: [launch("Music"), launch("Notes")])
    #expect(PlanCoverage.missingObjective(in: pair, request: "Open Music and open Notes") == nil)
  }

  @Test func genericSuccessAfterLaunchIsNotEvidenceForRemainingGoal() async {
    let brain = FakeReasoning(plan: Plan(goal: "Notiz erstellen", steps: [launch("Notizen")]))
    let actuator = FakeActuator()
    let decision = ScriptedDecision()
    await decision.set(reached: [0.99])
    await decision.set(frames: [["remaining_goal": .yesNo(probability: 0.02)]])
    await decision.set(hand: [.choice(choice: "needs_plan", confidence: 1, probabilities: ["needs_plan": 1])])
    let agent = Orchestrator(dependencies: .init(perceiver: FakePerceiver(), candidates: SimpleCandidates(),
      actuator: actuator, decision: decision, reasoning: brain, presenter: RecordingPresenter(),
      appInstalled: { $0 == "Notizen" }), settings: ReflexSettings(), sleep: { _ in })
    let result = await agent.run(request: "Notizen öffnen und eine Notiz erstellen")
    #expect(!result.stats.succeeded)
    #expect(await actuator.commands.map(\.action.kind) == [.openApp])
    #expect(await decision.requests.contains { $0.questions.contains { $0.id == "remaining_goal" } })
  }

  @Test func repeatedIncompletePlanCannotReportSuccess() async {
    let brain = FakeReasoning(plan: Plan(goal: "Notiz erstellen", steps: [launch("Notizen")]))
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: [.choice(choice: "needs_plan", confidence: 1, probabilities: ["needs_plan": 1])])
    let result = await h.orchestrator.run(request: "Notizen öffnen und eine Notiz erstellen")
    #expect(!result.stats.succeeded)
    #expect(await brain.planContexts.count == 2)
    #expect(await h.actuator.commands.isEmpty)
  }
}

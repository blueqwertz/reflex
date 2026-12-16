import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

@Suite struct OrchestratorTests {
  @Test func handwrittenPlanRunsToTheEnd() async throws {
    let h = Harness()
    let plan = Plan(goal: "Notiz", steps: [pressNewNote(), typeText()])
    let result = await h.orchestrator.run(plan: plan, request: "Neue Notiz mit Milch")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.stepsDone == 2)
    #expect(result.stats.decisionCalls == 4)  // pre + post per step
    let commands = await h.actuator.commands
    #expect(commands.count == 2)
    guard case .element(let snap, let element) = commands[0].target else {
      Issue.record("expected an element target")
      return
    }
    #expect(element.index == 1)
    #expect(snap == "s1")
    #expect(commands[0].windowId == 11)
    #expect(await h.presenter.clicks == 2)
    let last = await h.presenter.statuses.last
    #expect(last?.phase == .done)
  }

  @Test func preCheckBundlesGroundingRiskAndPrecondition() async throws {
    let h = Harness()
    var step = pressNewNote()
    step.precondition = "Die App Notizen ist im Vordergrund."
    _ = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    let first = try #require(await h.decision.requests.first)
    #expect(first.questions.map(\.id) == ["grounding", "risk", "precondition"])
    guard case .choice(let options) = first.questions[0].kind else {
      Issue.record("grounding must be a choice")
      return
    }
    #expect(options.map(\.label) == ["e1", "e2", "none"])
    #expect(first.state.contains("App: Notizen (com.apple.Notes)"))
    let post = try #require(await h.decision.requests.last)
    #expect(post.questions.map(\.id) == ["postcondition", "intent", "anomaly", "next"])
    #expect(post.state.contains("Action just performed: press the element"))
    #expect(post.state.contains("Target: Knopf"))
  }

  @Test func lowConfidenceWithoutSystem2Fails() async throws {
    let decision = ScriptedDecision()
    await decision.set(grounding: .choice(choice: "e1", confidence: 0.5, probabilities: ["e1": 0.5, "e2": 0.5]))
    let h = Harness(decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    guard case .failed = result.outcome else {
      Issue.record("expected failure, got \(result.outcome)")
      return
    }
    #expect(result.stats.escalations == ["lowConfidence"])
    #expect(await h.actuator.commands.isEmpty)
  }

  @Test func boxGroundingWhenTheChoiceIsUnsure() async throws {
    let shot = Screenshot(
      image: ImageAsset(ref: "screenshot-1", data: Data([1]), format: .jpeg, pixelWidth: 1000, pixelHeight: 800),
      frame: DriverRect(x: 100, y: 100, width: 1000, height: 800))
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(grounding: .choice(choice: "none", confidence: 0.9, probabilities: ["none": 0.9]))
    await decision.set(box: .box(NormalizedBox(top: 0.1, bottom: 0.2, left: 0.5, right: 0.6), confidence: 0.9))
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    let command = try #require(await h.actuator.commands.first)
    guard case .box(let bounds) = command.target else {
      Issue.record("Expected the box to survive grounding")
      return
    }
    #expect(abs(bounds.x - 600) < 0.001)
    #expect(abs(bounds.y - 180) < 0.001)
    #expect(abs(bounds.width - 100) < 0.001)
    #expect(abs(bounds.height - 80) < 0.001)
    let boxRequest = try #require(await h.decision.requests.first { $0.questions.contains { $0.id == "box" } })
    #expect(boxRequest.images.map(\.ref) == ["screenshot-1"])
  }

  @Test func escalationIsRepairedBySystem2() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "escalate"), (0.95, 0.0, "done")])
    let replacement = Step(
      id: "s1b", intent: "Menü Ablage > Neue Notiz", action: Action(kind: .menu, path: ["Ablage", "Neue Notiz"]),
      postcondition: "Eine neue Notiz ist offen.")
    let reasoning = FakeReasoning(patches: [PlanPatch(decision: .patch, fromStepId: "s1", steps: [replacement])])
    let h = Harness(decision: decision, reasoning: reasoning)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "Neue Notiz")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations == ["decisionRequested"])
    #expect(result.plan?.steps.map(\.id) == ["s1b"])
    let repair = try #require(await reasoning.repairRequests.first)
    #expect(repair.currentStepId == "s1")
    #expect(repair.reason == .decisionRequested)
    #expect(repair.context.frontmostApp == "Notizen")
    #expect(await h.actuator.commands.map(\.action.kind) == [.press, .menu])
  }

  /// System 2 sees the goal already reached after an unsure check: success, not an error.
  @Test func repairThatFindsTheGoalReachedSucceeds() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "escalate")])
    let reasoning = FakeReasoning(patches: [PlanPatch(decision: .done, reason: "orf.at ist schon offen")])
    let h = Harness(decision: decision, reasoning: reasoning)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "Öffne orf.at")
    #expect(result.outcome == .succeeded)
  }

  /// Out of repairs: the user is asked; "Aufhören" ends the task as failed, "Weiter" goes on.
  @Test func outOfRepairsAsksToContinue() async throws {
    func run(confirm: Bool) async -> (TaskResult, [String]) {
      let decision = ScriptedDecision()
      await decision.set(post: [(0.1, 0.0, "escalate"), (0.1, 0.0, "escalate"), (0.95, 0.0, "done")])
      let step = Step(id: "m", intent: "Menü", action: Action(kind: .menu, path: ["Ablage", "Neu"]), postcondition: "Neu offen.")
      var settings = ReflexSettings()
      settings.maxRepairsPerTask = 1
      let reasoning = FakeReasoning(patches: [
        PlanPatch(decision: .patch, fromStepId: "s1", steps: [step]),
        PlanPatch(decision: .patch, fromStepId: "m", steps: [Step(id: "m2", intent: "Menü", action: step.action, postcondition: "Neu offen.")]),
      ])
      let h = Harness(decision: decision, reasoning: reasoning, presenter: RecordingPresenter(confirm: confirm), settings: settings)
      let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "Neu")
      return (result, await h.presenter.prompts)
    }
    let (stopped, prompts) = await run(confirm: false)
    #expect(stopped.outcome != .succeeded)
    #expect(prompts.contains { $0.contains("Weiter versuchen?") })
    let (continued, _) = await run(confirm: true)
    #expect(continued.outcome == .succeeded)
  }

  @Test func secondRepairUsesTheDifficultModel() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "escalate"), (0.1, 0.0, "escalate"), (0.95, 0.0, "done")])
    func menuStep(_ id: String) -> Step {
      Step(id: id, intent: "Menü", action: Action(kind: .menu, path: ["Ablage", "Neue Notiz"]), postcondition: "Notiz offen.")
    }
    let first = FakeReasoning(patches: [PlanPatch(decision: .patch, fromStepId: "s1", steps: [menuStep("m1")])])
    let hard = FakeReasoning(patches: [PlanPatch(decision: .patch, fromStepId: "m1", steps: [menuStep("m2")])], modelId: "fake-opus")
    let h = Harness(decision: decision, reasoning: first, difficultReasoning: hard)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(await first.repairRequests.count == 1)
    let second = try #require(await hard.repairRequests.first)
    #expect(second.difficult)
    #expect(second.currentStepId == "m1")
    #expect(result.plan?.steps.map(\.id) == ["m2"])
  }

  @Test func patchedIrreversibleStepStillAsks() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "escalate"), (0.95, 0.0, "done")])
    let send = Step(
      id: "send", intent: "Senden", action: Action(kind: .key, keys: "cmd+return"), postcondition: "Gesendet.",
      risk: .irreversible)
    let presenter = RecordingPresenter(confirm: false)
    let reasoning = FakeReasoning(patches: [PlanPatch(decision: .patch, fromStepId: "s1", steps: [send])])
    let h = Harness(decision: decision, reasoning: reasoning, presenter: presenter)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .declined(stepId: "send"))
    #expect(await presenter.prompts.count == 1)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
  }

  @Test func askEndsWithAQuestion() async throws {
    let decision = ScriptedDecision()
    await decision.set(precondition: 0.1)
    var step = pressNewNote()
    step.precondition = "Notizen ist offen"
    let reasoning = FakeReasoning(patches: [PlanPatch(decision: .ask, question: "Welcher Ordner?")])
    let h = Harness(decision: decision, reasoning: reasoning)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.outcome == .needsInput("Welcher Ordner?"))
    #expect(result.stats.escalations == ["preconditionFailed"])
  }

  @Test func irreversibleStepNeedsConfirmation() async throws {
    let presenter = RecordingPresenter(confirm: false)
    let h = Harness(presenter: presenter)
    let step = pressNewNote(risk: .irreversible)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.outcome == .declined(stepId: "s1"))
    #expect(await presenter.prompts.count == 1)
    #expect(await h.actuator.commands.isEmpty)
  }

  @Test func highRiskRatingAlsoAsks() async throws {
    let decision = ScriptedDecision()
    await decision.set(risk: 0.9)
    let presenter = RecordingPresenter(confirm: true)
    let h = Harness(decision: decision, presenter: presenter)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote(risk: .none)]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(await presenter.prompts.count == 1)
  }

  @Test func waitsWhileTheUIIsBusy() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: Array(repeating: (0.3, 0.0, "wait"), count: 5) + [(0.9, 0.0, "done")])
    let h = Harness(decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
    #expect(await h.actuator.commands.count == 1)
    #expect(result.stats.decisionCalls == 7)
  }

  @Test func delayedResultIsCheckedBeforeRepeatingAnAction() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "retry"), (0.9, 0.0, "done")])
    let h = Harness(decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
    #expect(await h.actuator.commands.count == 1)
  }

  /// Canvas: the page changed only after both post-checks; the retry's pre-check sees the goal
  /// reached and does not click "Module" again.
  @Test func retryFirstChecksWhetherTheGoalIsReached() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "retry"), (0.1, 0.0, "retry"), (0.95, 0.0, "done")])
    let h = Harness(decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
    #expect(await h.actuator.commands.count == 1)
  }

  @Test func noEffectIsRetriedOnce() async throws {
    let decision = ScriptedDecision()
    // Two post-checks, then the retry's pre-check (goal not reached), then the post-check.
    await decision.set(post: [(0.1, 0.0, "retry"), (0.1, 0.0, "retry"), (0.1, 0.0, "retry"), (0.9, 0.0, "done")])
    let h = Harness(decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(await h.actuator.commands.count == 2)
  }

  @Test func typingIsNeverRepeatedBlindly() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "retry")])
    let h = Harness(decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [typeText(id: "t")]), request: "r")
    #expect(result.stats.escalations == ["postconditionFailed"])
    #expect(await h.actuator.commands.count == 1)
  }

  // Mac test 2.9: cmd+w worked, the check could not see it, the retry closed a second tab.
  @Test func shortcutIsNeverRepeatedBlindly() async throws {
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "retry")])
    let h = Harness(decision: decision)
    let closeTab = Step(id: "k", intent: "Tab schließen", action: Action(kind: .key, keys: "cmd+w"), postcondition: "Tab zu.")
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [closeTab]), request: "r")
    #expect(result.stats.escalations == ["postconditionFailed"])
    #expect(await h.actuator.commands.count == 1)
  }

  @Test func onlyIdempotentStepsMayRepeat() {
    func step(_ action: Action) -> Step { Step(id: "s", intent: "-", action: action, postcondition: "-") }
    #expect(Orchestrator.mayRepeat(step(Action(kind: .key, keys: "cmd+t"))) == false)
    #expect(Orchestrator.mayRepeat(step(Action(kind: .menu, path: ["Ablage", "Neu"]))) == false)
    #expect(Orchestrator.mayRepeat(step(Action(kind: .type, text: "x"))) == false)
    #expect(Orchestrator.mayRepeat(step(Action(kind: .scroll))) == true)
  }

  @Test func possiblyDispatchedActionIsCheckedNotRepeated() async throws {
    let actuator = FakeActuator(errors: [.refused(code: "exited", message: nil, mayHaveDispatched: true)])
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "retry")])
    let h = Harness(actuator: actuator, decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.stats.escalations == ["actionOutcomeUnknown"])
    #expect(await actuator.commands.count == 1)
  }

  @Test func possiblyDispatchedButDoneIsFine() async throws {
    let actuator = FakeActuator(errors: [.refused(code: "timedOut", message: nil, mayHaveDispatched: true)])
    let h = Harness(actuator: actuator)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
  }

  @Test func staleElementIsRetriedWithAFreshSnapshot() async throws {
    let actuator = FakeActuator(errors: [.refused(code: DriverRefusalCode.staleElement.rawValue, message: nil, mayHaveDispatched: false)])
    let h = Harness(actuator: actuator)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    let commands = await actuator.commands
    #expect(commands.count == 2)
    guard case .element(let first, _) = commands[0].target, case .element(let second, _) = commands[1].target else {
      Issue.record("expected element targets")
      return
    }
    #expect(first != second)
  }

  @Test func blockedAppSendsNothing() async throws {
    let h = Harness(perceiver: FakePerceiver(blocked: true))
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    guard case .failed(let why) = result.outcome else {
      Issue.record("expected failure")
      return
    }
    #expect(why.contains("Sperrliste"))
    #expect(await h.decision.requests.isEmpty)
  }

  @Test func systemStepsSkipGrounding() async throws {
    let h = Harness()
    let open = Step(
      id: "o", intent: "Notizen öffnen", action: Action(kind: .openApp, bundleId: "com.apple.Notes"),
      postcondition: "Notizen ist im Vordergrund.")
    let wait = Step(id: "w", intent: "kurz warten", action: Action(kind: .wait, seconds: 0.5), postcondition: "-")
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [open, wait]), request: "r")
    #expect(result.outcome == .succeeded)
    let requests = await h.decision.requests
    #expect(requests.count == 1)
    #expect(requests[0].questions.map(\.id) == ["postcondition", "intent", "anomaly", "next"])
  }

  @Test func planningUsesSystem2() async throws {
    let reasoning = FakeReasoning(plan: Plan(goal: "Notiz", steps: [pressNewNote()]))
    let h = Harness(reasoning: reasoning)
    let result = await h.orchestrator.run(request: "Leg eine Notiz an")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 1)
    let context = try #require(await reasoning.planContexts.first)
    #expect(context.runningApps == ["Finder", "Notizen"])
    #expect(context.visibleElements.contains("AXButton Neue Notiz"))
    #expect(context.locale == "de")
    let statuses = await h.presenter.statuses
    #expect(statuses.first?.mind == .system1)
    #expect(statuses.contains { $0.phase == .planning && $0.mind == .system2 })
  }

  @Test func withoutSystem2PlanningFails() async {
    let h = Harness()
    let result = await h.orchestrator.run(request: "x")
    #expect(result.outcome == .failed("no reasoning model configured"))
  }

  @Test func cancellingStops() async throws {
    let decision = ScriptedDecision()
    // Keep reporting that the UI is loading until the run is cancelled.
    await decision.set(post: [(0.1, 0.0, "wait")])
    let h = Harness(decision: decision, sleep: { try await Task.sleep(for: $0) })
    let task = Task { await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r") }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    let result = await task.value
    #expect(result.outcome == .stopped)
    #expect(await h.presenter.statuses.last?.phase == .stopped)
  }

  @Test func thresholdsComeFromTheSettingsPerModel() async throws {
    // A stricter threshold for this model id turns a 0.9 grounding into an escalation.
    var settings = ReflexSettings()
    var strict = EscalationThresholds()
    strict.groundingConfidence = 0.95
    settings.thresholdsByModel["fake-jev"] = strict
    let decision = ScriptedDecision()
    await decision.set(grounding: .choice(choice: "e1", confidence: 0.9, probabilities: ["e1": 0.9, "e2": 0.05]))
    let h = Harness(decision: decision, settings: settings)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.stats.escalations == ["lowConfidence"])
  }

  @Test func decisionLogRecordsModelIdsAndOutcome() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reflex-log-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let log = DecisionLog(directory: dir)
    let h = Harness(log: log)
    _ = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "Neue Notiz")
    await log.close()
    let file = dir.appendingPathComponent(DecisionLog.fileName(for: Date()))
    let entries = try DecisionLog.read(file)
    let decisions = entries.filter { $0.kind == .decision }
    #expect(decisions.count == 2)
    #expect(decisions.allSatisfy { $0.modelId == "fake-jev" && $0.answeredBy == "fake-jev-1" && $0.provider == "fake" })
    #expect(decisions[0].questions?.map(\.id) == ["grounding", "risk"])
    #expect(decisions[0].answers?["grounding"] != nil)
    let task = try #require(entries.last)
    #expect(task.kind == .task)
    #expect(task.stats?.succeeded == true)
    #expect(task.stats?.request == "Neue Notiz")
  }
}

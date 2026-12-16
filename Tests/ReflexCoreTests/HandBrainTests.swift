import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

struct HandBrainTests {
  private func choice(_ label: String, confidence: Double = 0.97) -> Answer {
    .choice(choice: label, confidence: confidence, probabilities: [label: confidence])
  }

  @Test func easyClickNeedsNoReasoning() async {
    let h = Harness(decision: ScriptedDecision(supportsImages: true))
    await h.decision.set(hand: [choice("a4")])
    let result = await h.orchestrator.run(request: "Klicke auf Neue Notiz")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 0)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
    #expect(await h.decision.requests.first?.questions.map(\.kind.name) == ["choice", "score"])
  }

  @Test func namedAppCanBeOpenedBeforeItAppearsInRunningApps() async {
    let h = Harness()
    await h.decision.set(hand: [choice("a0")])
    let result = await h.orchestrator.run(request: "Öffne Rechner")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 0)
    #expect(await h.actuator.commands.first?.action.appName == "Rechner")
  }

  @Test func uncertainDifficultyGetsOnePlanAndExecutesSubgoalsInOrder() async {
    let first = Step(id: "first", intent: "Neue Notiz öffnen", action: Action(kind: .delegate),
      postcondition: "Neue Notiz ist sichtbar.")
    let second = Step(id: "second", intent: "Zum Ende scrollen", action: Action(kind: .delegate),
      postcondition: "Das Ende ist sichtbar.")
    let brain = FakeReasoning(plan: Plan(goal: "Notiz vorbereiten", steps: [first, second]))
    let h = Harness(decision: ScriptedDecision(supportsImages: true), reasoning: brain)
    await h.decision.set(hand: [choice("a4"), choice("a4"), choice("a1")],
      difficulty: .score(score: 0.57, confidence: 0.37, probabilities: [0: 0.48, 1: 0.47, 2: 0.05]))
    let result = await h.orchestrator.run(request: "Notiz vorbereiten und zum Ende scrollen")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.stepsDone == 2)
    #expect(await brain.planContexts.count == 1)
    #expect(await brain.repairRequests.isEmpty)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press, .scroll])
  }

  @Test func loadingBudgetBacksOffAndRepairsWithoutRepeatingAction() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = DecisionLog(directory: directory)
    let brain = FakeReasoning(patches: [PlanPatch(decision: .done)])
    let h = Harness(reasoning: brain, settings: ReflexSettings(settleDelay: 0.1, maxWaitSeconds: 0.65), log: log)
    await h.decision.set(post: [(0.15, 0.0, "wait")])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    await log.close()
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations == ["loadingTimedOut"])
    #expect(await h.actuator.commands.count == 1)
    let item = try #require(TaskHistory.load(directory: directory).first)
    let waits = item.events.compactMap { $0.trace?.waitSeconds }
    #expect(waits.count == 3)
    #expect(waits[0] == 0.1 && waits[1] == 0.2 && abs(waits[2] - 0.35) < 0.05)
    #expect(item.events.contains { $0.kind == .postCheck && $0.reason == "loadingTimedOut" })
    #expect(item.events.contains { $0.kind == .reasoning && $0.phase == "repair"
      && $0.trace?.parameters?["reason"] == "loadingTimedOut" && $0.trace?.response?.contains("done") == true })
    #expect(item.events.contains { $0.kind == .action && $0.trace?.parameters?["command"] != nil
      && $0.trace?.response?.contains("axAction") == true && $0.latencyMs != nil })
    let replay = DecisionReplay.cases(from: item.events) { _, _ in nil }
    #expect(replay.cases.count == result.stats.decisionCalls)
  }

  @Test func aSlowPostCheckIsCancelledAtTheDeadline() async {
    let decision = ScriptedDecision()
    await decision.set(postDelay: .seconds(5))
    let brain = FakeReasoning(patches: [PlanPatch(decision: .done)])
    let h = Harness(decision: decision, reasoning: brain, settings: ReflexSettings(maxWaitSeconds: 0.1))
    let start = ContinuousClock.now
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations == ["loadingTimedOut"])
    #expect(ContinuousClock.now - start < .seconds(2))
  }

  @Test func failedDelegationReplansWithCompletedObjectives() async throws {
    let delegated = Step(id: "delegated", intent: "Zu unbekanntem Bereich wechseln", action: Action(kind: .delegate),
      postcondition: "Bereich ist sichtbar")
    let brain = FakeReasoning(plan: Plan(goal: "g", steps: [pressNewNote(id: "first"), delegated]),
      patches: [PlanPatch(decision: .patch, steps: [typeText()])])
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: [choice(HandRouting.deferLabel), choice(HandRouting.deferLabel)])
    let result = await h.orchestrator.run(request: "Mehrteilige Aufgabe")
    #expect(result.outcome == .succeeded)
    let repair = try #require(await brain.repairRequests.first)
    #expect(repair.completedStepIds == ["first"])
    #expect(repair.currentStepId == "delegated")
    #expect(await brain.planContexts.count == 1)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press, .type])
  }

  @Test(arguments: [true, false])
  func speculativeWriteOverlapsFocusCheckAndRollsBackWhenFocusFails(focusSucceeds: Bool) async {
    let desktop = PipelineDesktop(firstFocusSucceeds: focusSucceeds)
    let result = await runPipeline(desktop)
    #expect(result.outcome == .succeeded)
    #expect(result.stats.stepsDone == 2)
    #expect(await desktop.overlapped)
    #expect(await desktop.value == "Milch")
    let actions = await desktop.actions
    if focusSucceeds {
      #expect(actions.map(\.kind) == [.press, .setValue])
    } else {
      #expect(actions.map(\.kind) == [.press, .setValue, .setValue, .press, .type])
      #expect(actions[2].value == "")
    }
  }

  @Test func dependentInputWaitsForItsPrecondition() async {
    let desktop = PipelineDesktop(firstFocusSucceeds: true)
    let result = await runPipeline(desktop, precondition: "Textfeld hat Fokus")
    #expect(result.outcome == .succeeded)
    #expect(await desktop.actions.map(\.kind) == [.press, .type])
    #expect(await desktop.focusChecks == 0)
  }

  @Test func independentFieldWritesCanOverlap() async {
    let desktop = PipelineDesktop(firstFocusSucceeds: true, twoFields: true)
    let first = Step(id: "first", intent: "Erstes Feld setzen", action: Action(kind: .setValue, value: "Eins"),
      target: TargetSpec(description: "Suchfeld", roleHint: "AXTextField"), postcondition: "Eins steht im ersten Feld")
    let second = Step(id: "second", intent: "Zweites Feld setzen", action: Action(kind: .setValue, value: "Zwei"),
      target: TargetSpec(description: "Zweites Feld", roleHint: "AXTextField"), postcondition: "Zwei steht im zweiten Feld")
    let orchestrator = Orchestrator(
      dependencies: .init(perceiver: desktop, candidates: PipelineCandidates(), actuator: desktop,
        decision: desktop, presenter: RecordingPresenter()), settings: ReflexSettings(), sleep: { _ in })
    let result = await orchestrator.run(plan: Plan(goal: "Felder befüllen", steps: [first, second]), request: "Felder befüllen")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.stepsDone == 2)
    #expect(await desktop.overlapped)
    #expect(await desktop.value == "Eins")
    #expect(await desktop.secondValue == "Zwei")
    #expect(await desktop.actions.count == 2)
  }

  private func runPipeline(_ desktop: PipelineDesktop, precondition: String? = nil) async -> TaskResult {
    let target = TargetSpec(description: "Suchfeld", roleHint: "AXTextField")
    let focus = Step(id: "focus", intent: "Suchfeld fokussieren", action: .press, target: target,
      postcondition: "Suchfeld ist fokussiert")
    let type = Step(id: "text", intent: "Text eingeben", action: .type("Milch"), target: target,
      precondition: precondition, postcondition: "Suchfeld enthält Milch")
    let orchestrator = Orchestrator(
      dependencies: .init(perceiver: desktop, candidates: PipelineCandidates(), actuator: desktop,
        decision: desktop, presenter: RecordingPresenter()), settings: ReflexSettings(), sleep: { _ in })
    return await orchestrator.run(plan: Plan(goal: "Suchfeld befüllen", steps: [focus, type]), request: "Milch eingeben")
  }
}

private struct PipelineCandidates: CandidateBuilding {
  func build(from snapshot: DriverSnapshotResult, target: TargetSpec?, excludingPid: Int?, limit: Int) -> CandidateSet {
    CandidateSet(candidates: snapshot.elements.filter { $0.label == target?.description }.map {
      Candidate(id: "field", element: $0, label: "Suchfeld", score: 1)
    }, interactiveCount: 1)
  }

  func outline(of snapshot: DriverSnapshotResult, excludingPid: Int?, limit: Int) -> [String] {
    snapshot.elements.compactMap(\.value)
  }
}

private actor PipelineDesktop: Perceiver, Actuator, DecisionModel {
  nonisolated let descriptor = ModelDescriptor(role: .decision, provider: "fake", modelId: "fake-jev")
  nonisolated let capabilities = DecisionCapabilities(questionKinds: ["choice", "yesNo"],
    maxChoiceOptions: 255, maxScoreLevels: 10, supportsImages: false, imageSideRange: 280...1568)
  let firstFocusSucceeds: Bool
  let twoFields: Bool
  private(set) var value = ""
  private(set) var secondValue = ""
  private(set) var overlapped = false
  private(set) var actions: [Action] = []
  private(set) var focusChecks = 0
  private var focused = false
  private var snapshot = 0

  init(firstFocusSucceeds: Bool, twoFields: Bool = false) {
    self.firstFocusSucceeds = firstFocusSucceeds
    self.twoFields = twoFields
  }

  func frontmostApp() async -> AppRef? { notesApp }
  func runningApp(bundleId: String) async -> AppRef? { notesApp }
  func runningAppNames() async -> [String] { ["Notizen"] }

  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    snapshot += 1
    let field = DriverElement(index: 1, role: "AXTextField", identifier: "search", label: "Suchfeld", value: value,
      focused: focused, settableAttributes: ["AXValue"])
    var elements = [field]
    if twoFields {
      elements.append(DriverElement(index: 2, role: "AXTextField", identifier: "second", label: "Zweites Feld",
        value: secondValue, settableAttributes: ["AXValue"]))
    }
    return AppObservation(app: app, windowId: 11,
      snapshot: DriverSnapshotResult(snapshotId: "test-\(snapshot)", target: DriverTarget(pid: app.pid, windowId: 11),
        windowTitle: "Notizen", elements: elements))
  }

  func execute(_ command: ActionCommand) async throws -> ActionReport {
    actions.append(command.action)
    switch command.action.kind {
    case .press: focused = firstFocusSucceeds || actions.filter { $0.kind == .press }.count > 1
    case .setValue:
      if case .element(_, let field) = command.target, field.identifier == "second" {
        secondValue = command.action.value ?? ""
      } else {
        value = command.action.value ?? ""
      }
    case .type: value += command.action.text ?? ""
    default: break
    }
    return ActionReport(route: "AX", dispatched: true)
  }

  func decide(_ request: DecisionRequest) async throws -> DecisionResult {
    var answers: [String: Answer] = [:]
    let verifiesFirstWrite = twoFields && request.state.contains("Erstes Feld setzen")
      && request.questions.contains { $0.id == StateComposer.QuestionID.postcondition }
    if verifiesFirstWrite {
      for _ in 0..<100 where secondValue != "Zwei" { try await Task.sleep(for: .milliseconds(2)) }
      overlapped = secondValue == "Zwei"
    }
    for question in request.questions {
      switch question.id {
      case StateComposer.QuestionID.focus:
        focusChecks += 1
        let clickWorked = focused
        for _ in 0..<100 where value != "Milch" { try await Task.sleep(for: .milliseconds(2)) }
        overlapped = value == "Milch"
        answers[question.id] = .yesNo(probability: clickWorked ? 0.99 : 0.01)
      case StateComposer.QuestionID.grounding:
        answers[question.id] = .choice(choice: "field", confidence: 0.99, probabilities: ["field": 0.99])
      case StateComposer.QuestionID.risk, StateComposer.QuestionID.anomaly:
        answers[question.id] = .yesNo(probability: 0.01)
      case StateComposer.QuestionID.postcondition, StateComposer.QuestionID.precondition, StateComposer.QuestionID.intent:
        answers[question.id] = .yesNo(probability: twoFields || focused ? 0.99 : 0.01)
      case StateComposer.QuestionID.next:
        let next = twoFields || focused ? "done" : "retry"
        answers[question.id] = .choice(choice: next, confidence: 0.99, probabilities: [next: 0.99])
      default: break
      }
    }
    return DecisionResult(answers: answers, answeredBy: descriptor.modelId, usage: nil, latency: .zero)
  }
}

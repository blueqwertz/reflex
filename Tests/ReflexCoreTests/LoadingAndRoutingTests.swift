import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// Regressions from the Canvas run of 2026-12-16 ("öffne canvas wu und öffne von
/// verfassungsrecht das modul 3"): steps went on while the page was still loading, an unlisted
/// target was clicked by a weak box, and unsure action choices used up the repair budget.
struct LoadingAndRoutingTests {
  private let shot = Screenshot(
    image: ImageAsset(ref: "screenshot-1", data: Data([1]), format: .jpeg, pixelWidth: 1000, pixelHeight: 800),
    frame: DriverRect(x: 100, y: 100, width: 1000, height: 800))

  private func openCanvas() -> Step {
    Step(id: "open", intent: "Canvas öffnen", action: Action(kind: .openURL, url: "https://canvas.wu.ac.at"),
      postcondition: "Die Adressleiste zeigt canvas.wu.ac.at.", risk: .none)
  }

  private func delegated(target: TargetSpec?) -> Step {
    Step(id: "d", intent: "Neue Notiz anlegen", action: Action(kind: .delegate), target: target,
      postcondition: "Eine neue Notiz ist offen.")
  }

  private let newNoteTarget = TargetSpec(description: "Knopf „Neue Notiz“", textHints: ["Neue Notiz"])

  private func events(_ directory: URL) throws -> [DecisionLogEntry] {
    try #require(TaskHistory.load(directory: directory).first).events
  }

  @Test func resultSeenWhileLoadingWaitsUntilTheScreenSettles() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = DecisionLog(directory: directory)
    let h = Harness(settings: ReflexSettings(settleDelay: 0.05, maxWaitSeconds: 5), log: log)
    await h.decision.set(post: [(0.98, 0.02, "wait"), (0.98, 0.02, "wait"), (0.98, 0.02, "done"), (0.95, 0.02, "done")])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [openCanvas(), pressNewNote()]), request: "r")
    await log.close()
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
    let all = try events(directory)
    #expect(all.filter { $0.kind == .wait && $0.reason == "loading" && $0.stepId == "open" }.count == 2)
    // The press came only after the third look at the loaded page.
    let pressIndex = try #require(all.firstIndex { $0.kind == .action && $0.stepId == "s1" })
    #expect(all[..<pressIndex].filter { $0.kind == .decision && $0.phase == "post" }.count == 3)
  }

  @Test func resultSeenWhileLoadingIsDoneWhenTheBudgetEnds() async {
    let h = Harness(settings: ReflexSettings(settleDelay: 0.05, maxWaitSeconds: 0.3))
    await h.decision.set(post: [(0.98, 0.02, "wait")])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [openCanvas()]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
  }

  @Test func missingTargetIsWaitedForWhileThePreconditionIsUnsure() async throws {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(
      groundings: [.choice(choice: "none", confidence: 0.96, probabilities: ["none": 0.96])],
      preconditions: [0.3])
    var step = pressNewNote()
    step.precondition = "Die Notizliste ist sichtbar."
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.outcome == .succeeded)
    let command = try #require(await h.actuator.commands.first)
    guard case .element(_, let element) = command.target else {
      Issue.record("Expected the element found after waiting, not a box")
      return
    }
    #expect(element.label == "Neue Notiz")
    #expect(await decision.requests.allSatisfy { !$0.questions.contains { $0.id == "box" } })
  }

  @Test(arguments: [true, false])
  func waitingForAMissingTargetStopsWhenNothingChanges(ambiguous: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = DecisionLog(directory: directory)
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(grounding: ambiguous
      ? .choice(choice: "e1", confidence: 0.4, probabilities: ["e1": 0.4, "e2": 0.35, "none": 0.1])
      : .choice(choice: "none", confidence: 0.96, probabilities: ["none": 0.96]))
    await decision.set(precondition: 0.6)
    await decision.set(box: .box(NormalizedBox(top: 0.1, bottom: 0.2, left: 0.5, right: 0.6), confidence: 0.9))
    var step = pressNewNote()
    step.precondition = "Die Notizliste ist sichtbar."
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision, log: log)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    await log.close()
    #expect(result.outcome == .succeeded)
    let waits = try events(directory).filter { $0.kind == .wait && $0.reason == "target-missing" }
    // Ambiguous candidates are not waited for; an unlisted target once, then the view is unchanged.
    #expect(waits.count == (ambiguous ? 0 : 1))
  }

  @Test func delegatedInstructionTextIsNeverTyped() async {
    let h = Harness()
    let step = Step(id: "d", intent: "Den neuesten Beitrag anklicken",
      action: Action(kind: .delegate, text: "Auf der Startseite die oberste Schlagzeile anklicken, sodass sich der Artikel öffnet."),
      target: TargetSpec(description: "Die oberste Schlagzeile", roleHint: "AXLink", textHints: ["Neue Notiz"]),
      postcondition: "Ein Artikel ist offen.")
    await h.decision.set(hand: [
      .choice(choice: "a1", confidence: 0.5, probabilities: ["a1": 0.5, "a0": 0.2, HandRouting.deferLabel: 0.3])
    ])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
    let routing = await h.decision.requests.first { $0.questions.contains { $0.id == HandRouting.choiceID } }
    guard case .choice(let options)? = routing?.questions.first?.kind else {
      Issue.record("Expected a choice")
      return
    }
    #expect(!options.contains { $0.description?.hasPrefix("type") == true })
  }

  @Test func weakBoxForAnUnlistedTargetIsNotClicked() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(grounding: .choice(choice: "none", confidence: 0.96, probabilities: ["none": 0.96]))
    await decision.set(box: .box(NormalizedBox(top: 0.33, bottom: 0.38, left: 0.15, right: 0.18), confidence: 0.65))
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision,
      settings: ReflexSettings(maxWaitSeconds: 0.5))
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.stats.escalations.first == "noMatchingElement")
    #expect(await h.actuator.commands.isEmpty)
  }

  @Test func confirmedUnlistedControlCanBeClickedOnce() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(grounding: .choice(choice: "none", confidence: 0.96, probabilities: ["none": 0.96]))
    await decision.set(box: .box(NormalizedBox(top: 0.33, bottom: 0.38, left: 0.15, right: 0.18), confidence: 0.65))
    await decision.set(frames: [["box_identity": .yesNo(probability: 0.99)]])
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision,
      settings: ReflexSettings(maxWaitSeconds: 0.5))
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.stats.succeeded)
    #expect(await h.actuator.commands.count == 1)
  }

  @Test func optionsPressingTheSameElementAreMerged() async throws {
    let h = Harness()
    await h.decision.set(hand: [
      .choice(choice: "a0", confidence: 0.5, probabilities: ["a0": 0.5, "a2": 0.4, HandRouting.deferLabel: 0.1])
    ])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [delegated(target: newNoteTarget)]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 0)
    let routing = try #require(await h.decision.requests.first { $0.questions.contains { $0.id == HandRouting.choiceID } })
    guard case .choice(let options)? = routing.questions.first?.kind else {
      Issue.record("Expected a choice")
      return
    }
    // No scrolling while the target is listed; one option per element plus the planned target.
    #expect(!options.contains { $0.description?.hasPrefix("scroll") == true })
    #expect(options.count == 4)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
  }

  @Test func unsureDelegationGroundsThePlannedTargetBeforeSystem2() async {
    let brain = FakeReasoning(patches: [PlanPatch(decision: .abort)])
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: [
      .choice(choice: "a1", confidence: 0.5, probabilities: ["a1": 0.5, "a0": 0.2, HandRouting.deferLabel: 0.3])
    ])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [delegated(target: newNoteTarget)]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(await brain.repairRequests.isEmpty)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
  }

  @Test func repairsAfterUnsureChoicesDoNotUseTheRepairBudget() async {
    let brain = FakeReasoning(patches: [
      PlanPatch(decision: .patch, fromStepId: "d", steps: [delegated(target: nil)]),
      PlanPatch(decision: .patch, fromStepId: "d", steps: [pressNewNote(id: "d")]),
    ])
    let presenter = RecordingPresenter(confirm: false)
    let h = Harness(reasoning: brain, presenter: presenter, settings: ReflexSettings(maxRepairsPerTask: 1))
    let wantsPlan = Answer.choice(choice: HandRouting.deferLabel, confidence: 0.9, probabilities: [HandRouting.deferLabel: 0.9])
    await h.decision.set(hand: [wantsPlan, wantsPlan])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [delegated(target: nil)]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(await brain.repairRequests.count == 2)
    #expect(await presenter.prompts.isEmpty)
  }

  @Test(arguments: [false, true])
  func plannedWaitEndsAsSoonAsJevSeesItsResult(loading: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = DecisionLog(directory: directory)
    let h = Harness(settings: ReflexSettings(settleDelay: 0.05), log: log)
    await h.decision.set(post: loading
      ? [(0.95, 0.02, "done"), (0.2, 0.02, "wait"), (0.95, 0.02, "done")]
      : [(0.95, 0.02, "done")])
    let wait = Step(id: "w", intent: "Warten, bis die Liste geladen ist", action: Action(kind: .wait, seconds: 3),
      postcondition: "Die Liste ist sichtbar.")
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote(), wait]), request: "r")
    await log.close()
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
    let all = try events(directory)
    #expect(!all.contains { $0.kind == .wait && $0.reason == "planned" })
    #expect(all.filter { $0.kind == .decision && $0.phase == "post" && $0.stepId == "w" }.count == (loading ? 2 : 1))
    #expect(all.filter { $0.kind == .wait && $0.reason == "loading" && $0.stepId == "w" }.count == (loading ? 1 : 0))
  }

  @Test func plannedWaitWithoutAResultToCheckStaysFixed() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = DecisionLog(directory: directory)
    let h = Harness(log: log)
    let wait = Step(id: "w", intent: "Warten", action: Action(kind: .wait, seconds: 2), postcondition: "-")
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [wait]), request: "r")
    await log.close()
    #expect(result.outcome == .succeeded)
    let all = try events(directory)
    #expect(all.contains { $0.kind == .wait && $0.reason == "planned" && $0.trace?.waitSeconds == 2 })
  }

  @Test(arguments: [true, false])
  func targetBelowTheFoldIsScrolledIntoViewAndCheckedFirst(alreadyDone: Bool) async throws {
    let perceiver = ScrollingPerceiver()
    let decision = ScriptedDecision()
    await decision.set(post: alreadyDone ? [(0.95, 0.02, "done")] : [(0.1, 0.02, "retry"), (0.95, 0.02, "done")])
    let h = Harness(decision: decision)
    let orchestrator = Orchestrator(
      dependencies: Orchestrator.Dependencies(
        perceiver: perceiver, candidates: SimpleCandidates(), actuator: h.actuator, decision: decision,
        reasoning: nil, difficultReasoning: nil, presenter: h.presenter, log: nil, ownPid: 1),
      settings: ReflexSettings(), sleep: { _ in })
    let result = await orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    let commands = await h.actuator.commands
    #expect(commands.first?.action.direction == .intoView)
    #expect(commands.map(\.action.kind) == (alreadyDone ? [.scroll] : [.scroll, .press]))
    let pre = await decision.requests.filter { $0.questions.contains { $0.id == StateComposer.QuestionID.grounding } }
    #expect(pre.count == 2)
    #expect(pre.last?.questions.contains { $0.id == StateComposer.QuestionID.postcondition } == true)
  }
}

/// A window whose "Neue Notiz" button starts below the visible area until it is revealed.
actor ScrollingPerceiver: Perceiver {
  private var revealed = false
  private var counter = 0

  func reveal() { revealed = true }
  func frontmostApp() async -> AppRef? { notesApp }
  func runningAppNames() async -> [String] { ["Notizen"] }

  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    counter += 1
    // The first observation is the one before the reveal; every later one shows the button.
    let y: Double = counter == 1 ? 1500 : 400
    let snapshot = DriverSnapshotResult(
      snapshotId: "s\(counter)", target: DriverTarget(pid: 400, windowId: 11), windowTitle: "Notizen",
      elements: [
        DriverElement(index: 0, role: "AXWindow", label: "Notizen", frame: DriverRect(x: 0, y: 0, width: 1000, height: 800)),
        DriverElement(index: 1, parentIndex: 0, role: "AXButton", label: "Neue Notiz",
          frame: DriverRect(x: 100, y: y, width: 80, height: 24), actions: ["Press", "ScrollToVisible"]),
      ])
    return AppObservation(app: app, windowId: 11, windowTitle: "Notizen", snapshot: snapshot)
  }
}


/// Chrome's find bar: key events were sent, but the field kept its old text.
actor FindBarPerceiver: Perceiver {
  let reflectsTyping: Bool
  private var counter = 0

  init(reflectsTyping: Bool) { self.reflectsTyping = reflectsTyping }
  func frontmostApp() async -> AppRef? { notesApp }
  func runningAppNames() async -> [String] { ["Notizen"] }

  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    counter += 1
    let value = reflectsTyping && counter > 1 ? "Fall 12" : "export"
    let snapshot = DriverSnapshotResult(
      snapshotId: "s\(counter)", target: DriverTarget(pid: 400, windowId: 11), windowTitle: "Notizen",
      elements: [
        DriverElement(index: 0, role: "AXWindow", label: "Notizen", frame: DriverRect(x: 0, y: 0, width: 1000, height: 800)),
        DriverElement(index: 1, parentIndex: 0, role: "AXTextArea", label: "Find", value: value,
          frame: DriverRect(x: 800, y: 80, width: 180, height: 30), settableAttributes: ["AXValue", "AXFocused"]),
      ])
    return AppObservation(app: app, windowId: 11, windowTitle: "Notizen", snapshot: snapshot)
  }
}

struct TypingFallbackTests {
  private func run(_ perceiver: FindBarPerceiver, text: String) async -> (TaskResult, [ActionCommand]) {
    let actuator = FakeActuator()
    let decision = ScriptedDecision()
    let orchestrator = Orchestrator(
      dependencies: Orchestrator.Dependencies(
        perceiver: perceiver, candidates: SimpleCandidates(), actuator: actuator, decision: decision,
        presenter: RecordingPresenter(), ownPid: 1),
      settings: ReflexSettings(), sleep: { _ in })
    let step = Step(id: "s1", intent: "Fall 12 suchen", action: .type(text),
      target: TargetSpec(description: "Find", roleHint: "AXTextArea"), postcondition: "Das Suchfeld zeigt Fall 12.")
    let result = await orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    return (result, await actuator.commands)
  }

  @Test(arguments: [false, true])
  func unchangedFieldGetsTheTextThroughAX(submit: Bool) async {
    let (result, commands) = await run(FindBarPerceiver(reflectsTyping: false), text: submit ? "Fall 12\n" : "Fall 12")
    #expect(result.outcome == .succeeded)
    #expect(commands.map(\.action.kind) == (submit ? [.type, .setValue, .key] : [.type, .setValue]))
    #expect(commands[1].action.value == "Fall 12")
  }

  @Test func typedTextThatArrivedIsLeftAlone() async {
    let (result, commands) = await run(FindBarPerceiver(reflectsTyping: true), text: "Fall 12")
    #expect(result.outcome == .succeeded)
    #expect(commands.map(\.action.kind) == [.type])
  }

  @Test func downloadPressesAreNotRepeated() {
    let download = Step(id: "d", intent: "Datei herunterladen", action: .press,
      target: TargetSpec(description: "Link Download Fall 12.pdf"), postcondition: "-")
    #expect(!Orchestrator.mayRepeat(download))
    #expect(Orchestrator.mayRepeat(pressNewNote()))
  }
}

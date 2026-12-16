import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// Routing cases for "der erste Artikel" (order and position need the picture), exact names for
/// the options Jev picks from, same-named controls kept apart unless they are one control listed
/// twice, and one targeted second look at a low precondition before escalating.
struct SpatialAndExactRoutingTests {
  private let caps = DecisionCapabilities(questionKinds: ["choice", "score", "yesNo"], maxChoiceOptions: 255,
    maxScoreLevels: 10, supportsImages: false, imageSideRange: 280...1568)
  private let shot = Screenshot(
    image: ImageAsset(ref: "screenshot-1", data: Data([1]), format: .jpeg, pixelWidth: 1000, pixelHeight: 800),
    frame: DriverRect(x: 100, y: 100, width: 1000, height: 800))

  private func objective(_ request: String) -> Step {
    Step(id: "hand", intent: request, action: Action(kind: .delegate), postcondition: "The requested result is visible: \(request)")
  }

  private func observation(_ elements: [DriverElement]) -> AppObservation {
    AppObservation(app: notesApp, windowId: 11, windowTitle: "Artikel",
      snapshot: DriverSnapshotResult(snapshotId: "s1", target: DriverTarget(pid: 400, windowId: 11),
        windowTitle: "Artikel", elements: elements))
  }

  // MARK: Spatial and ordinal words

  @Test func orderAndPositionWordsAskForThePicture() {
    #expect(HandRouting.spatialOrdinal(in: "öffne den ersten Artikel"))
    #expect(HandRouting.spatialOrdinal(in: "Klick oben links"))
    #expect(HandRouting.spatialOrdinal(in: "click the top link"))
    #expect(!HandRouting.spatialOrdinal(in: "öffne Notizen"))
    #expect(!HandRouting.spatialOrdinal(in: "Neue Notiz anlegen"))
  }

  @Test func onlyHarmlessKindsMayBeReCheckedAndPressed() {
    #expect(HandRouting.harmless(pressNewNote()))
    #expect(!HandRouting.harmless(pressNewNote(risk: .irreversible)))
    #expect(!HandRouting.harmless(Step(id: "t", intent: "Text eingeben", action: .type("Milch"),
      target: TargetSpec(description: "Feld"), postcondition: "Das Feld enthält Milch")))
  }

  // MARK: Exact names

  @Test func onlyTheExactNameCountsAsTheTarget() {
    #expect(HandRouting.namesExactly("Verfassungsrecht", TargetSpec(description: "Verfassungsrecht")))
    #expect(!HandRouting.namesExactly("0721 Verfassungsrecht", TargetSpec(description: "Verfassungsrecht")))
    #expect(HandRouting.namesExactly("modul 3", TargetSpec(description: "Modul 3")))
    #expect(HandRouting.namesExactly("Café", TargetSpec(description: "x", textHints: ["cafe"])))
    #expect(!HandRouting.namesExactly("Modul 3", nil))
  }

  @Test func hintWordInsideALongerNameIsNotGrouped() throws {
    let course = DriverElement(index: 5, role: "AXLink", label: "Verfassungsrecht", frame: DriverRect(x: 0, y: 100, width: 10, height: 10))
    let exercise = DriverElement(index: 9, role: "AXLink", label: "Verfassungsrecht Übung", frame: DriverRect(x: 0, y: 200, width: 10, height: 10))
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e5", element: course, label: "AXLink 'Verfassungsrecht'", score: 1),
      Candidate(id: "e9", element: exercise, label: "AXLink 'Verfassungsrecht Übung'", score: 1),
    ], interactiveCount: 2)
    let step = Step(id: "s", intent: "Verfassungsrecht öffnen", action: Action(kind: .delegate),
      target: TargetSpec(description: "Verfassungsrecht", roleHint: "AXLink", textHints: ["Verfassungsrecht"]),
      postcondition: "Verfassungsrecht ist offen")
    let routing = HandRouting(step: step, observation: observation([course, exercise]), candidates: candidates,
      apps: [], earlier: [], capabilities: caps, initial: true, launchable: [])
    // Options: the course link (a0), the exercise link (a1), the planned target last.
    #expect(routing.actions.count == 3)
    let planned = try #require(routing.actions.lastIndex { $0.target?.description == "Verfassungsrecht" })
    // The exact course link represents the planned target; the exercise link stays its own control.
    #expect(routing.groups[planned] == 0)
    #expect(routing.groups[1] == 1)
  }

  // MARK: Same names, different controls

  @Test func sameNameUnderTheSameParentIsOneControlUnderDifferentParentsIsNot() {
    // Articles: each "Weiterlesen" link sits in its own container.
    let first = DriverElement(index: 4, parentIndex: 3, role: "AXLink", label: "Weiterlesen", frame: DriverRect(x: 0, y: 100, width: 10, height: 10))
    let second = DriverElement(index: 8, parentIndex: 7, role: "AXLink", label: "Weiterlesen", frame: DriverRect(x: 0, y: 200, width: 10, height: 10))
    let third = DriverElement(index: 9, parentIndex: 7, role: "AXLink", label: "Weiterlesen", frame: DriverRect(x: 0, y: 300, width: 10, height: 10))
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e4", element: first, label: "AXLink 'Weiterlesen'", score: 0),
      Candidate(id: "e8", element: second, label: "AXLink 'Weiterlesen'", score: 0),
      Candidate(id: "e9", element: third, label: "AXLink 'Weiterlesen'", score: 0),
    ], interactiveCount: 3)
    let routing = HandRouting(step: objective("öffne den ersten Artikel"), observation: observation([first, second, third]),
      candidates: candidates, apps: [], earlier: [], capabilities: caps, initial: true, loop: true, launchable: [])
    let links = routing.actions.indices.filter { routing.actions[$0].target?.description == "Weiterlesen" }
    #expect(links.count == 3)
    guard links.count == 3 else { return }
    // The first link stands alone; the two under the same container are one control.
    #expect(routing.groups[links[0]] == links[0])
    #expect(routing.groups[links[1]] == links[1])
    #expect(routing.groups[links[2]] == links[1])
  }

  // MARK: Narrowed question keeps the top listed element

  @Test func narrowedQuestionKeepsTheTopListedElementOfAnAmbiguousGroup() throws {
    let a = DriverElement(index: 5, role: "AXButton", label: "Modul 3", frame: DriverRect(x: 0, y: 500, width: 10, height: 10))
    let b = DriverElement(index: 9, role: "AXButton", label: "Modul 3", frame: DriverRect(x: 0, y: 900, width: 10, height: 10))
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e5", element: a, label: "AXButton 'Modul 3'", score: 1),
      Candidate(id: "e9", element: b, label: "AXButton 'Modul 3'", score: 1),
    ], interactiveCount: 2)
    let step = Step(id: "s", intent: "Modul 3 öffnen", action: Action(kind: .delegate),
      target: TargetSpec(description: "Modul 3", textHints: ["Modul 3"]), postcondition: "Modul 3 ist offen")
    let routing = HandRouting(step: step, observation: observation([a, b]), candidates: candidates,
      apps: [], earlier: [], capabilities: caps, initial: true, launchable: [])
    // Two listed elements and the planned target; the planned target represents both.
    #expect(routing.actions.count == 3)
    let planned = try #require(routing.actions.lastIndex { $0.target?.roleHint == nil })
    let answer = DecisionResult(answers: [HandRouting.choiceID: .choice(choice: "a\(planned)", confidence: 0.6,
      probabilities: ["a\(planned)": 0.5, "a0": 0.3, "a1": 0.1, HandRouting.deferLabel: 0.1])],
      answeredBy: "jev", usage: nil, latency: .zero)
    let narrow = try #require(routing.narrowed(answer))
    // The planned target and the element Jev favored most (a0, 0.3), not the less likely one.
    #expect(narrow.actions.map { $0.target?.roleHint } == [nil, "AXButton"])
    #expect(narrow.actions.last?.target?.description == "Modul 3")
    #expect(narrow.actions.count == 2)
  }

  // MARK: Targeted second look at a low precondition

  @Test func spatialStepsGroundOnThePictureWhenAllowed() async {
    let step = Step(id: "s", intent: "Den ersten Artikel öffnen", action: .press,
      target: TargetSpec(description: "Artikel", roleHint: "AXLink"), postcondition: "Der Artikel ist offen")
    let decision = ScriptedDecision(supportsImages: true)
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    _ = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    let grounding = await decision.requests.first { $0.questions.contains { $0.id == StateComposer.QuestionID.grounding } }
    #expect(grounding?.images.isEmpty == false)
  }

  @Test func screenshotsStayOffWhenTheSettingsForbidThem() async {
    let step = Step(id: "s", intent: "Den ersten Artikel öffnen", action: .press,
      target: TargetSpec(description: "Artikel", roleHint: "AXLink"), postcondition: "Der Artikel ist offen")
    let decision = ScriptedDecision(supportsImages: true)
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision,
      settings: ReflexSettings(sendScreenshots: false))
    _ = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    let grounding = await decision.requests.first { $0.questions.contains { $0.id == StateComposer.QuestionID.grounding } }
    #expect(grounding?.images.isEmpty == true)
  }

  @Test func lowPreconditionOnAnExactHarmlessPressGetsOneTargetedLook() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(groundings: [], preconditions: [0.2, 0.9])
    var step = pressNewNote()
    step.precondition = "Notizen ist offen"
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.escalations.isEmpty)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
    // The first look (with grounding and risk) and exactly one targeted precondition question.
    let preconditionOnly = await decision.requests.filter {
      $0.questions.map(\.id) == [StateComposer.QuestionID.precondition]
    }
    #expect(preconditionOnly.count == 1)
    #expect(preconditionOnly.first?.images.isEmpty == false)
  }

  @Test func lowPreconditionStillEscalatesWhenTheLookAgreesItIsUnmet() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(groundings: [], preconditions: [0.2, 0.3])
    var step = pressNewNote()
    step.precondition = "Notizen ist offen"
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.stats.escalations.first == "preconditionFailed")
    #expect(await h.actuator.commands.isEmpty)
    // The look was made once: no second targeted check follows a confirmed unmet precondition.
    let preconditionOnly = await decision.requests.filter {
      $0.questions.map(\.id) == [StateComposer.QuestionID.precondition]
    }
    #expect(preconditionOnly.count == 1)
  }

  @Test func irreversiblePressIsNeverRechecked() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(groundings: [], preconditions: [0.2, 0.9])
    var step = pressNewNote(risk: .irreversible)
    step.precondition = "Notizen ist offen"
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.stats.escalations.first == "preconditionFailed")
    #expect(await h.actuator.commands.isEmpty)
    let preconditionOnly = await decision.requests.filter {
      $0.questions.map(\.id) == [StateComposer.QuestionID.precondition]
    }
    #expect(preconditionOnly.isEmpty)
  }

  @Test func inexactTargetIsNotRechecked() async {
    let decision = ScriptedDecision(supportsImages: true)
    await decision.set(groundings: [], preconditions: [0.2, 0.9])
    var step = pressNewNote()
    step.precondition = "Notizen ist offen"
    step.target = TargetSpec(description: "Knopf „Neue Notiz“", roleHint: "AXButton", textHints: ["Notiz"])
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: decision)
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    #expect(result.stats.escalations.first == "preconditionFailed")
    #expect(await h.actuator.commands.isEmpty)
    let preconditionOnly = await decision.requests.filter {
      $0.questions.map(\.id) == [StateComposer.QuestionID.precondition]
    }
    #expect(preconditionOnly.isEmpty)
  }
}

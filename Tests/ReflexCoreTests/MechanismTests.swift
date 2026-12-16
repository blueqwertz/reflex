import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// Cases from the runs of 15/16 December 2026 that motivated the mechanism changes: a second,
/// narrowed Jev question, filtered options, facts before model judgments, toggle state, the
/// anomaly re-check, memory-known sites and Spotlight files.
struct MechanismTests {
  private let policy = EscalationPolicy(thresholds: EscalationThresholds())
  private let caps = DecisionCapabilities(questionKinds: ["choice", "score", "yesNo"], maxChoiceOptions: 255,
    maxScoreLevels: 10, supportsImages: false, imageSideRange: 280...1568)

  private func objective(_ request: String) -> Step {
    Step(id: "hand", intent: request, action: Action(kind: .delegate), postcondition: "The requested result is visible: \(request)")
  }

  private func observation(_ elements: [DriverElement]) -> AppObservation {
    AppObservation(app: notesApp, windowId: 11, windowTitle: "Canvas",
      snapshot: DriverSnapshotResult(snapshotId: "s1", target: DriverTarget(pid: 400, windowId: 11),
        windowTitle: "Canvas", elements: elements))
  }

  // MARK: Options

  @Test func spokenAppIsOfferedOnlyWhenInstalled() {
    let step = objective("öffne canvas wu")
    let none = HandRouting(step: step, observation: nil, candidates: nil, apps: [], earlier: [], capabilities: caps,
      initial: true, loop: true, launchable: [])
    #expect(!none.actions.contains { $0.action.kind == .openApp })
    let installed = HandRouting(step: objective("öffne Rechner"), observation: nil, candidates: nil, apps: [], earlier: [],
      capabilities: caps, initial: true, loop: true, launchable: ["Rechner"])
    #expect(installed.actions.first?.action.appName == "Rechner")
  }

  @Test func memoryNotesGiveTheSiteAndTheModelIsAskedOtherwise() {
    let notes = ["Canvas WU ist die Website canvas.wu.ac.at im Browser, nicht die App Canvas.",
      "Die Datei Fall12.pdf liegt in Downloads.", "In Chrome hilft cmd+l."]
    #expect(HandRouting.knownURLs(in: notes, request: "öffne canvas wu") == ["https://canvas.wu.ac.at"])
    #expect(HandRouting.knownURLs(in: notes, request: "öffne fall12") == [])
    let known = HandRouting(step: objective("öffne canvas wu"), observation: nil, candidates: nil, apps: [], earlier: [],
      capabilities: caps, initial: true, loop: true, canGenerate: true, launchable: [], knownURLs: ["https://canvas.wu.ac.at"])
    #expect(known.actions.map(\.action.url) == ["https://canvas.wu.ac.at"])
    let unknown = HandRouting(step: objective("öffne canvas wu"), observation: nil, candidates: nil, apps: [], earlier: [],
      capabilities: caps, initial: true, loop: true, canGenerate: true, launchable: [])
    #expect(unknown.actions.map(\.action.url) == ["{{hand_url}}"])
  }

  @Test func modelAnswersAreParsedStrictly() {
    #expect(HandRouting.parsedURL("https://canvas.wu.ac.at") == "https://canvas.wu.ac.at")
    #expect(HandRouting.parsedURL("Die Adresse ist canvas.wu.ac.at.") == "https://canvas.wu.ac.at")
    #expect(HandRouting.parsedURL("NONE") == nil)
    #expect(HandRouting.parsedKeys("`cmd+alt+g`") == "cmd+alt+g")
    #expect(HandRouting.parsedKeys("Drücke cmd+alt+g") == nil)
    #expect(HandRouting.parsedKeys("none") == nil)
  }

  @Test func sameNamedElementsCountTogether() {
    let a = DriverElement(index: 5, role: "AXButton", label: "Modul 3", frame: DriverRect(x: 0, y: 500, width: 10, height: 10))
    let b = DriverElement(index: 9, role: "AXButton", label: "Modul 3", frame: DriverRect(x: 0, y: 900, width: 10, height: 10))
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e5", element: a, label: "AXButton 'Modul 3'", score: 1),
      Candidate(id: "e9", element: b, label: "AXButton 'Modul 3'", score: 1),
    ], interactiveCount: 2)
    let routing = HandRouting(step: objective("öffne modul 3"), observation: observation([a, b]), candidates: candidates,
      apps: [], earlier: [], capabilities: caps, initial: true, loop: true, launchable: [])
    let first = routing.actions.firstIndex { $0.target?.description == "Modul 3" }!
    let second = routing.actions.lastIndex { $0.target?.description == "Modul 3" }!
    #expect(first != second)
    let merged = routing.merged(.choice(choice: "a\(first)", confidence: 0.5,
      probabilities: ["a\(first)": 0.5, "a\(second)": 0.45, "needs_plan": 0.05]))
    #expect(merged == .choice(choice: "a\(first)", confidence: 0.95, probabilities: ["a\(first)": 0.95, "needs_plan": 0.05]))
  }

  // MARK: Narrowed second question

  @Test func plausibleFavoriteIsAskedAgainAmongFewOptions() throws {
    let course = DriverElement(index: 7, role: "AXLink", label: "0721 Verfassungsrecht", actions: ["Press"])
    let other = DriverElement(index: 8, role: "AXLink", label: "Kurseinstellungen", actions: ["Press"])
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e7", element: course, label: "AXLink '0721 Verfassungsrecht'", score: 1),
      Candidate(id: "e8", element: other, label: "AXLink 'Kurseinstellungen'", score: 0),
    ], interactiveCount: 2)
    let routing = HandRouting(step: objective("öffne hier verfassungsrecht modul 3"), observation: observation([course, other]),
      candidates: candidates, apps: [], earlier: [], capabilities: caps, initial: true, loop: true, launchable: [])
    let index = try #require(routing.actions.firstIndex { $0.target?.description == "0721 Verfassungsrecht" })
    let otherIndex = try #require(routing.actions.firstIndex { $0.target?.description == "Kurseinstellungen" })
    let first = DecisionResult(answers: [
      HandRouting.choiceID: .choice(choice: "a\(index)", confidence: 0.65,
        probabilities: ["a\(index)": 0.66, "needs_plan": 0.15, "a\(otherIndex)": 0.05]),
      HandRouting.difficultyID: .score(score: 0.59, confidence: 0.11, probabilities: [0: 0.64, 1: 0.13, 2: 0.23]),
    ], answeredBy: "jev", usage: nil, latency: .zero)
    #expect(routing.selected(first, policy: policy) == nil)
    #expect(routing.explain(first, policy: policy).contains("confidence 0.65 < 0.85"))
    let narrow = try #require(routing.narrowed(first))
    #expect(narrow.actions.map(\.target?.description) == ["0721 Verfassungsrecht", "Kurseinstellungen"])
    #expect(narrow.request.questions.map(\.id) == [HandRouting.choiceID])
    let second = DecisionResult(answers: [HandRouting.choiceID: .choice(choice: "a0", confidence: 0.96,
      probabilities: ["a0": 0.96, "a1": 0.02, "needs_plan": 0.02])], answeredBy: "jev", usage: nil, latency: .zero)
    #expect(narrow.selected(second, policy: policy)?.target?.description == "0721 Verfassungsrecht")

    // No clear favorite, or a task Jev rates hard: straight to the plan.
    let close = DecisionResult(answers: [HandRouting.choiceID: .choice(choice: "a\(index)", confidence: 0.45,
      probabilities: ["a\(index)": 0.45, "needs_plan": 0.4])], answeredBy: "jev", usage: nil, latency: .zero)
    #expect(routing.narrowed(close) == nil)
    var hard = first
    hard.answers[HandRouting.difficultyID] = .score(score: 1.4, confidence: 0.1, probabilities: [0: 0.2, 1: 0.2, 2: 0.6])
    #expect(routing.narrowed(hard) == nil)
  }

  @Test func narrowedQuestionAvoidsThePlan() async {
    let h = Harness(decision: ScriptedDecision(supportsImages: true), reasoning: FakeReasoning())
    await h.decision.set(hand: [
      .choice(choice: "a4", confidence: 0.6, probabilities: ["a4": 0.6, "needs_plan": 0.2, "a1": 0.1]),
      .choice(choice: "a0", confidence: 0.95, probabilities: ["a0": 0.95, "needs_plan": 0.05]),
    ])
    let result = await h.orchestrator.run(request: "Klicke auf Neue Notiz")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 0)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press])
    #expect(await h.decision.requests.contains { $0.questions.map(\.id) == [HandRouting.choiceID] })
  }

  @Test func modelNamedAddressIsOpenedWithoutAPlan() async {
    let brain = FakeReasoning()
    await brain.set(generated: "https://canvas.wu.ac.at")
    let h = Harness(reasoning: brain)
    // Five words after the verb: no app guess, so the model-named address is a0.
    await h.decision.set(hand: [.choice(choice: "a0", confidence: 0.95, probabilities: ["a0": 0.95])])
    let result = await h.orchestrator.run(request: "öffne die website von canvas wu")
    #expect(result.outcome == .succeeded)
    #expect(await brain.planContexts.isEmpty)
    #expect(await h.actuator.commands.first?.action.url == "https://canvas.wu.ac.at")
  }

  // MARK: Facts before judgments

  @Test func factsProveToggleFocusTypingAndAddress() {
    let closed = DriverElement(index: 3, role: "AXButton", label: "Modul 3", actions: ["Press"], expanded: false)
    var open = closed
    open.expanded = true
    let press = Step(id: "s", intent: "Modul 3 öffnen", action: .press, target: TargetSpec(description: "Modul 3"),
      postcondition: "Modul 3 ist aufgeklappt")
    #expect(StateVerifier.verify(step: press, target: .element(snapshotId: "a", element: closed), before: nil,
      after: observation([open])) == .met("AXButton 'Modul 3' is now expanded"))

    let field = DriverElement(index: 4, role: "AXTextField", label: "Page", value: "298", focused: false)
    var focused = field
    focused.focused = true
    #expect(StateVerifier.verify(step: press, target: .element(snapshotId: "a", element: field), before: nil,
      after: observation([focused])) != .unknown)

    let typing = Step(id: "t", intent: "Suchbegriff eingeben", action: .type("export"),
      target: TargetSpec(description: "Suchfeld"), postcondition: "Das Suchfeld enthält export")
    var typed = field
    typed.value = "export"
    #expect(StateVerifier.verify(step: typing, target: .element(snapshotId: "a", element: field), before: nil,
      after: observation([typed])) == .met("AXTextField now contains the typed text"))
    let submit = Step(id: "t", intent: "Suchen", action: .type("export\n"), target: TargetSpec(description: "Suchfeld"),
      postcondition: "Treffer sichtbar")
    #expect(StateVerifier.verify(step: submit, target: .element(snapshotId: "a", element: field), before: nil,
      after: observation([typed])) == .unknown)

    let url = Step(id: "u", intent: "Canvas öffnen", action: Action(kind: .openURL, url: "https://canvas.wu.ac.at"),
      postcondition: "Canvas Dashboard sichtbar")
    let address = DriverElement(index: 1, role: "AXTextField", label: "Address and search bar", value: "canvas.wu.ac.at/")
    #expect(StateVerifier.verify(step: url, target: .none, before: nil, after: observation([address]))
      == .opened("address field shows 'canvas.wu.ac.at/'"))
    let elsewhere = DriverElement(index: 1, role: "AXTextField", label: "Address", value: "orf.at")
    #expect(StateVerifier.verify(step: url, target: .none, before: nil, after: observation([elsewhere])) == .unknown)
  }

  @Test func togglesInTheAskedStateAreNotPressed() {
    let open = DriverElement(index: 3, role: "AXButton", label: "Modul 3", expanded: true)
    let request = "öffne verfassungsrecht modul 3"
    #expect(Orchestrator.toggleAlreadyThere(open, wording: ["press the element on Modul 3", "", request], subject: request)
      == "already expanded")
    #expect(Orchestrator.toggleAlreadyThere(open, wording: ["Modul 3 zuklappen"], subject: "Modul 3 zuklappen") == nil)
    let closed = DriverElement(index: 3, role: "AXButton", label: "Modul 3", expanded: false)
    #expect(Orchestrator.toggleAlreadyThere(closed, wording: ["öffne modul 3"], subject: "öffne modul 3") == nil)
    // A sort header in Finder reports "collapsed"; it is not what "schließe das Fenster" means.
    let header = DriverElement(index: 5, role: "AXButton", label: "Name", expanded: false)
    #expect(Orchestrator.toggleAlreadyThere(header, wording: ["press the element on Name", "schließe das fenster"],
      subject: "schließe das fenster") == nil)
    let box = DriverElement(index: 4, role: "AXCheckBox", label: "Updates", value: "1")
    #expect(Orchestrator.toggleAlreadyThere(box, wording: ["Automatische Updates aktivieren"],
      subject: "Automatische Updates aktivieren") == "already on")
    #expect(Orchestrator.toggleAlreadyThere(box, wording: ["Updates deaktivieren"], subject: "Updates deaktivieren") == nil)
  }

  @Test func scrollAreaLimitsTheVisibleArea() {
    let window = DriverElement(index: 0, role: "AXWindow", frame: DriverRect(x: 0, y: 0, width: 1000, height: 1000))
    let area = DriverElement(index: 1, parentIndex: 0, role: "AXScrollArea", frame: DriverRect(x: 0, y: 100, width: 1000, height: 700))
    let low = DriverElement(index: 2, parentIndex: 1, role: "AXButton", label: "Modul 3",
      frame: DriverRect(x: 100, y: 880, width: 200, height: 30))
    #expect(Orchestrator.isOutsideView(low, in: observation([window, area, low])))
    let high = DriverElement(index: 3, parentIndex: 1, role: "AXButton", label: "Modul 2",
      frame: DriverRect(x: 100, y: 400, width: 200, height: 30))
    #expect(!Orchestrator.isOutsideView(high, in: observation([window, area, high])))
  }

  @Test func unsureAnomalyIsLookedAtOnceMore() {
    #expect(policy.judgePostAction(postcondition: 0.05, anomaly: 0.66, next: "retry", attempt: 1, waits: 0, retryable: true) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.05, anomaly: 0.66, next: "retry", attempt: 1, waits: 1, retryable: true,
      anomalyRechecked: true) == .escalate(.anomaly))
    #expect(policy.judgePostAction(postcondition: 0.05, anomaly: 0.95, next: "retry", attempt: 1, waits: 0, retryable: true)
      == .escalate(.anomaly))
  }

  @Test func strictAnomalyQuestionIsAskedOnTheSecondLook() async {
    let h = Harness()
    await h.decision.set(post: [(0.1, 0.7, "retry"), (0.95, 0.1, "done")])
    let result = await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "r")
    #expect(result.outcome == .succeeded)
    let anomalies = await h.decision.requests.compactMap { $0.questions.first { $0.id == StateComposer.QuestionID.anomaly } }
    #expect(anomalies.map(\.instructions) == [StateComposer.anomalyQuestion, StateComposer.strictAnomalyQuestion])
  }

  // MARK: Files and memory

  @Test func spotlightFindsTheNamedBook() {
    #expect(FileFinder.wantsFile("öffne das strafprozessrecht buch von seiler"))
    #expect(!FileFinder.wantsFile("öffne canvas wu"))
    #expect(FileFinder.searchWords("öffne das strafprozessrecht buch von seiler") == ["strafprozessrecht", "seiler"])
    let home = "/Users/t"
    let output = """
      /Users/t/Library/CloudStorage/OneDrive-WUWien/Bücher/seiler-2022-strafprozessrecht.pdf
      /Users/t/Library/Caches/seiler-strafprozessrecht.pdf
      /Users/t/Notes/seiler strafprozessrecht notes.app
      \(FileFinder.separator)
      /Users/t/Documents/seiler.pdf
      """
    #expect(FileFinder.rank(output: output, home: home).map(\.lastPathComponent) == ["seiler-2022-strafprozessrecht.pdf"])
    #expect(FileFinder.command(for: ["strafprozessrecht", "seiler"])
      == "mdfind -name 'strafprozessrecht' 2>/dev/null | grep -i -- 'seiler' | head -15")
  }

  @Test func openedSiteIsRememberedUnderItsSpokenName() {
    #expect(Orchestrator.siteLesson(request: "öffne canvas wu", opened: ["https://canvas.wu.ac.at/"])
      == "Website „canvas wu“ ist canvas.wu.ac.at (https://canvas.wu.ac.at).")
    #expect(Orchestrator.siteLesson(request: "öffne orf.at", opened: ["https://orf.at"]) == nil)
    #expect(Orchestrator.siteLesson(request: "öffne canvas wu und dann modul 3", opened: ["https://canvas.wu.ac.at"]) == nil)
  }
}

import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// Jev-first routing: a running app named by its words ("spotify pausieren") or an installed app
/// suffix ("Spotify öffnen") is the next step even when the task is rated hard. A hard rating still
/// vetoes everything except one clear, harmless press on a listed element. Negation, quotes,
/// ambiguous names and risky verbs keep the gates.
struct JevFirstRoutingTests {
  private let policy = EscalationPolicy(thresholds: EscalationThresholds())
  private let caps = DecisionCapabilities(questionKinds: ["choice", "score", "yesNo"], maxChoiceOptions: 255,
    maxScoreLevels: 10, supportsImages: false, imageSideRange: 280...1568)

  private func routing(_ request: String, apps: [String] = [], launchable: [String]? = nil, initial: Bool = true,
                       risk: Risk = .none, observation: AppObservation? = nil,
                       candidates: CandidateSet? = nil) -> HandRouting {
    let step = Step(id: "hand", intent: request, action: Action(kind: .delegate),
      postcondition: "The requested result is visible: \(request)", risk: risk)
    return HandRouting(step: step, observation: observation, candidates: candidates, apps: apps, earlier: [],
      capabilities: caps, initial: initial, loop: true, launchable: launchable)
  }

  private func reply(_ answers: [String: Answer]) -> DecisionResult {
    DecisionResult(answers: answers, answeredBy: "fake", usage: nil, latency: .zero)
  }

  private func choice(_ probabilities: [String: Double]) -> Answer {
    let top = probabilities.max { $0.value < $1.value }?.key ?? HandRouting.deferLabel
    return .choice(choice: top, confidence: probabilities[top] ?? 0, probabilities: probabilities)
  }

  /// Rated hard: score 1.6 and 70 % on the hard level.
  private let hard = Answer.score(score: 1.6, confidence: 0.1, probabilities: [0: 0.1, 1: 0.2, 2: 0.7])

  private func openAppIndex(_ routing: HandRouting, _ name: String) throws -> Int {
    try #require(routing.actions.firstIndex { $0.action.kind == .openApp && $0.action.appName == name })
  }

  // MARK: Running app named by its words

  @Test func previewSpotifyPauseTakesTheRunningAppDespiteHardRating() throws {
    let hand = routing("spotify pausieren", apps: ["Preview", "Spotify"])
    #expect(hand.directApp == "Spotify")
    let index = try openAppIndex(hand, "Spotify")
    // Open Spotify .64, needs_plan .23, rated hard .70: the app is taken, not the plan.
    let result = reply([HandRouting.choiceID: choice(["a\(index)": 0.64, HandRouting.deferLabel: 0.23]),
      HandRouting.difficultyID: hard])
    #expect(hand.ratedHard(result))
    let step = try #require(hand.selected(result, policy: policy))
    #expect(step.action.kind == .openApp)
    #expect(step.action.appName == "Spotify")
  }

  @Test func wordOrderDoesNotMatter() {
    #expect(routing("pausiere bitte Spotify", apps: ["Spotify"]).directApp == "Spotify")
    #expect(routing("Spotify bitte pausieren", apps: ["Spotify"]).directApp == "Spotify")
  }

  @Test func ambiguousNamesAreNotTaken() {
    // Two running apps named in the request: no single app to take first.
    #expect(routing("Calendar und Mail synchronisieren", apps: ["Calendar", "Mail"]).directApp == nil)
    // Of two overlapping names the longer one is the app; a shorter one inside it is not a second app.
    #expect(routing("Apple Music pausieren", apps: ["Music", "Apple Music"]).directApp == "Apple Music")
    #expect(routing("Music pausieren", apps: ["Music", "Apple Music"]).directApp == "Music")
  }

  @Test func negationKeepsTheGates() {
    #expect(routing("nicht Spotify pausieren", apps: ["Spotify"]).directApp == nil)
    #expect(routing("Spotify nicht pausieren", apps: ["Spotify"]).directApp == nil)
    #expect(routing("kein Spotify", apps: ["Spotify"]).directApp == nil)
    #expect(routing("Don't pause Spotify", apps: ["Spotify"]).directApp == nil)
  }

  @Test func quotedNameIsContentNotAnApp() {
    #expect(routing("tippe \"Spotify\" ins Suchfeld", apps: ["Spotify"]).directApp == nil)
    #expect(routing("suche „Spotify“ pausieren", apps: ["Spotify"]).directApp == nil)
    // The name outside the quotes still counts; the quoted text is typed content.
    #expect(routing("Spotify pausieren und \"Hallo\" schreiben", apps: ["Spotify"]).directApp == "Spotify")
  }

  @Test func quittingOrDeletingTheAppIsNotOpened() {
    #expect(routing("Spotify beenden", apps: ["Spotify"]).directApp == nil)
    #expect(routing("schließe Spotify", apps: ["Spotify"]).directApp == nil)
    #expect(routing("Spotify löschen", apps: ["Spotify"]).directApp == nil)
  }

  @Test func irreversibleOrLaterTurnKeepsTheGates() throws {
    let risky = routing("spotify pausieren", apps: ["Spotify"], risk: .irreversible)
    let index = try openAppIndex(risky, "Spotify")
    let result = reply([HandRouting.choiceID: choice(["a\(index)": 0.9, HandRouting.deferLabel: 0.1]),
      HandRouting.difficultyID: hard])
    #expect(risky.selected(result, policy: policy) == nil)
    // Not the first turn: the named app is no longer the exception.
    let later = routing("spotify pausieren", apps: ["Spotify"], initial: false)
    #expect(later.directApp == nil)
  }

  // MARK: Installed app with the verb after the name

  @Test func installedSuffixNamesTheApp() throws {
    #expect(HandRouting.firstAppName(in: "Spotify öffnen") == "Spotify")
    let installed = routing("Spotify öffnen", launchable: ["Spotify"])
    #expect(installed.directApp == "Spotify")
    let index = try openAppIndex(installed, "Spotify")
    let result = reply([HandRouting.choiceID: choice(["a\(index)": 0.64, HandRouting.deferLabel: 0.23]),
      HandRouting.difficultyID: hard])
    #expect(installed.selected(result, policy: policy)?.action.appName == "Spotify")
  }

  @Test func unconfirmedSuffixIsRefused() {
    // No installed check, or not installed: the suffix name is only a guess.
    #expect(routing("Spotify öffnen", launchable: nil).directApp == nil)
    #expect(routing("Spotify öffnen", launchable: []).directApp == nil)
    // And no guessed open-app option either (existing plans say "Den ersten Artikel öffnen").
    #expect(routing("Den ersten Artikel öffnen").actions.allSatisfy { $0.action.kind != .openApp })
    #expect(routing("Spotify öffnen", launchable: nil).actions.allSatisfy { $0.action.kind != .openApp })
  }

  @Test func confirmedSuffixOffersTheAppOption() {
    let hand = routing("Spotify öffnen", launchable: ["Spotify"])
    #expect(hand.actions.contains { $0.action.kind == .openApp && $0.action.appName == "Spotify" })
  }

  // MARK: Hard rating vetoes everything but one clear listed press

  @Test func hardTaskTakesOneClearListedPress() throws {
    let play = DriverElement(index: 5, role: "AXButton", label: "Wiedergabe",
      frame: DriverRect(x: 0, y: 500, width: 10, height: 10))
    let next = DriverElement(index: 6, role: "AXButton", label: "Weiter",
      frame: DriverRect(x: 0, y: 600, width: 10, height: 10))
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e5", element: play, label: "AXButton 'Wiedergabe'", score: 0),
      Candidate(id: "e6", element: next, label: "AXButton 'Weiter'", score: 0),
    ], interactiveCount: 2)
    let observation = AppObservation(app: notesApp, windowId: 11, windowTitle: "Spotify",
      snapshot: DriverSnapshotResult(snapshotId: "s1", target: DriverTarget(pid: 400, windowId: 11),
        windowTitle: "Spotify", elements: [play, next]))
    let hand = routing("Wiedergabe drücken", observation: observation, candidates: candidates)
    let index = try #require(hand.actions.firstIndex { $0.action.kind == .press && $0.target?.description == "Wiedergabe" })

    let clear = reply([HandRouting.choiceID: choice(["a\(index)": 0.9, HandRouting.deferLabel: 0.05]),
      HandRouting.difficultyID: hard])
    let step = try #require(hand.selected(clear, policy: policy))
    #expect(step.action.kind == .press)
    #expect(step.target?.description == "Wiedergabe")

    // Only 50 % for the press: the rating stays a veto.
    let unsure = reply([HandRouting.choiceID: choice(["a\(index)": 0.5, HandRouting.deferLabel: 0.3]),
      HandRouting.difficultyID: hard])
    #expect(hand.selected(unsure, policy: policy) == nil)

    // Needs_plan on top: no pick.
    let deferred = reply([HandRouting.choiceID: choice(["a\(index)": 0.2, HandRouting.deferLabel: 0.7]),
      HandRouting.difficultyID: hard])
    #expect(hand.selected(deferred, policy: policy) == nil)
  }

  @Test func hardTaskKeepsTheVetoWithoutListedElements() {
    // Nothing on screen to press: a hard rating still sends the task to a plan.
    let hand = routing("Wiedergabe drücken")
    let result = reply([HandRouting.choiceID: choice(["a0": 0.95, HandRouting.deferLabel: 0.05]),
      HandRouting.difficultyID: hard])
    #expect(hand.selected(result, policy: policy) == nil)
  }

  @Test func compoundObjectiveAllowsAClearNextPress() throws {
    let play = DriverElement(index: 5, role: "AXButton", label: "Wiedergabe",
      frame: DriverRect(x: 0, y: 500, width: 10, height: 10))
    let candidates = CandidateSet(candidates: [
      Candidate(id: "e5", element: play, label: "AXButton 'Wiedergabe'", score: 0),
    ], interactiveCount: 1)
    let observation = AppObservation(app: notesApp, windowId: 11, windowTitle: "Spotify",
      snapshot: DriverSnapshotResult(snapshotId: "s1", target: DriverTarget(pid: 400, windowId: 11),
        windowTitle: "Spotify", elements: [play]))
    let hand = routing("Wiedergabe drücken und zum Ende scrollen", observation: observation, candidates: candidates)
    let index = try #require(hand.actions.firstIndex { $0.action.kind == .press && $0.target?.description == "Wiedergabe" })
    let clear = reply([HandRouting.choiceID: choice(["a\(index)": 0.97, HandRouting.deferLabel: 0.01]),
      HandRouting.difficultyID: hard])
    #expect(hand.selected(clear, policy: policy)?.action.kind == .press)
  }

  @Test func difficultyIsAskedAboutTheNextAction() {
    let question = routing("spotify pausieren", apps: ["Spotify"]).request.questions
      .first { $0.id == HandRouting.difficultyID }
    #expect(question?.instructions.contains("next action") == true)
  }
}

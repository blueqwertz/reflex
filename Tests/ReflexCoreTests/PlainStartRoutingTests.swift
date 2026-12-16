import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// Plain explicit starts ("öffne Rechner") are taken before the app in front is observed; the start
/// is never repeated; the search term is never the app a request starts with; and the loop asks
/// for the end result and the next step separately.
struct PlainStartRoutingTests {
  private let caps = DecisionCapabilities(questionKinds: ["choice", "score", "yesNo"], maxChoiceOptions: 255,
    maxScoreLevels: 10, supportsImages: false, imageSideRange: 280...1568)

  // MARK: - Detection

  @Test func explicitFirstClauseNamesTheStartedApp() {
    #expect(HandRouting.explicitStart(in: "öffne Rechner", apps: []) == "Rechner")
    #expect(HandRouting.explicitStart(in: "Spotify öffnen und suche Bob Marley", apps: ["Spotify"]) == "Spotify")
    #expect(HandRouting.explicitStart(in: "Open Notes and search for Blue Moon", apps: ["Notes"]) == "Notes")
    #expect(HandRouting.explicitStart(in: "Öffne Notizen, bob marley", apps: []) == "Notizen")
  }

  @Test func negatedConditionalRiskyOrSourceDependentStartsAreNotPlain() {
    let refused = [
      "öffne Rechner nicht",                          // negated
      "öffne Rechner, wenn er nicht offen ist",       // conditional
      "öffne Rechner, falls möglich",                 // conditional
      "öffne Rechner und lösche den Papierkorb",      // risky
      "öffne Notizen und fasse den Artikel zusammen", // depends on what the source shows
      "öffne Notizen und nimm diesen Text",           // deictic: what is shown now
      "schließe Rechner",                             // no start
      "spiel Bob Marley ab",                          // no app clause
      "Bitte öffne Rechner",                          // verb is not first
    ]
    for request in refused {
      #expect(HandRouting.explicitStart(in: request, apps: ["Rechner", "Notizen"]) == nil, "\(request)")
    }
  }

  @Test func requestNamingAnotherRunningAppIsNotPlain() {
    // Copying from Safari depends on Safari's content, so the start is not taken blind.
    #expect(HandRouting.explicitStart(in: "öffne Notizen und kopiere den Text aus Safari",
      apps: ["Safari", "Notizen"]) == nil)
  }

  @Test func plainStartIsTheWholeRequest() {
    #expect(HandRouting.isPlainStart("öffne Rechner.", app: "Rechner"))
    #expect(HandRouting.isPlainStart("Spotify öffnen", app: "Spotify"))
    #expect(!HandRouting.isPlainStart("öffne Rechner und suche X", app: "Rechner"))
    #expect(!HandRouting.isPlainStart("öffne Rechner", app: "Notizen"))
  }

  // MARK: - Search term

  @Test func theStartedAppIsNeverTheSearchTerm() {
    let request = "Öffne Spotify und suche Bob Marley"
    #expect(SemanticQuery.spans(in: request).contains { $0.text == "Spotify" })
    let spans = SemanticQuery.spans(in: request, excluding: ["Spotify"])
    #expect(!spans.contains { $0.text.localizedCaseInsensitiveContains("spotify") })
    #expect(spans.contains { $0.text == "Bob Marley" })
  }

  // MARK: - Routing

  @Test func openedAppIsNotOfferedAgain() {
    let step = Step(id: "hand", intent: "öffne Rechner und tippe 5", action: Action(kind: .delegate),
      postcondition: "The requested result is visible: öffne Rechner und tippe 5")
    func offersOpen(_ opened: [String]) -> Bool {
      HandRouting(step: step, observation: nil, candidates: nil, apps: ["Rechner"], earlier: [],
        capabilities: caps, initial: false, loop: true, progress: ["open Rechner: done"],
        userRequest: step.intent, openedApps: opened).actions.contains { $0.action.kind == .openApp }
    }
    #expect(offersOpen([]))
    #expect(!offersOpen(["Rechner"]))
  }

  @Test func loopSeparatesEndResultFromNextStep() throws {
    let step = Step(id: "hand", intent: "Spiel Bob Marley ab", action: Action(kind: .delegate),
      postcondition: "The requested result is visible: Spiel Bob Marley ab")
    let routing = HandRouting(step: step, observation: nil, candidates: nil, apps: [], earlier: [],
      capabilities: caps, initial: false, loop: true, progress: ["search Bob Marley: done"])
    #expect(routing.request.state.contains("Next step:"))
    #expect(routing.request.state.contains("intermediate step"))
    let choice = try #require(routing.request.questions.first { $0.id == HandRouting.choiceID })
    #expect(choice.instructions.contains("end result"))
    let reached = try #require(routing.request.questions.first { $0.id == HandRouting.reachedID })
    #expect(reached.instructions.contains("Results or a player left from earlier"))
  }
}

/// The orchestrator takes a plain start before observing the app in front and never offers the
/// same start again while working on the rest of the request.
struct PlainStartOrchestratorTests {
  private func agent(_ actuator: FakeActuator, _ decision: ScriptedDecision, _ presenter: RecordingPresenter = RecordingPresenter(),
                     installed: Set<String> = ["Notizen"]) async -> Orchestrator {
    let perceiver = FakePerceiver()
    await perceiver.setApp(AppRef(pid: 123, bundleId: "org.example", name: "Preview"))
    return Orchestrator(dependencies: .init(perceiver: perceiver, candidates: SimpleCandidates(),
      actuator: actuator, decision: decision, reasoning: FakeReasoning(), presenter: presenter,
      appInstalled: { installed.contains($0) }), settings: ReflexSettings(), sleep: { _ in })
  }

  private func choiceRequests(_ decision: ScriptedDecision) async -> [DecisionRequest] {
    await decision.requests.filter { $0.questions.contains { $0.id == HandRouting.choiceID } }
  }

  @Test func plainInstalledStartOpensWithoutAskingJev() async {
    let actuator = FakeActuator()
    let decision = ScriptedDecision()
    let agent = await agent(actuator, decision)
    let result = await agent.run(request: "Öffne Notizen")
    #expect(result.stats.succeeded)
    #expect(await actuator.commands.map(\.action.kind) == [.openApp])
    #expect(await choiceRequests(decision).isEmpty)
    #expect(result.stats.reasoningCalls == 0)
  }

  @Test func conditionalStartStillGoesThroughTheDecision() async {
    let actuator = FakeActuator()
    let decision = ScriptedDecision()
    await decision.set(hand: [.choice(choice: HandRouting.deferLabel, confidence: 1,
      probabilities: [HandRouting.deferLabel: 1])])
    let agent = await agent(actuator, decision)
    _ = await agent.run(request: "Öffne Notizen, wenn sie noch nicht offen ist")
    #expect(!(await choiceRequests(decision)).isEmpty)
  }

  @Test func startedAppIsNotOpenedAgainWhileWorkingOnTheRest() async {
    let actuator = FakeActuator()
    let decision = ScriptedDecision()
    // Turn 1 (after the start) hands over: only the offered options matter here.
    await decision.set(hand: [.choice(choice: HandRouting.deferLabel, confidence: 1,
      probabilities: [HandRouting.deferLabel: 1])])
    let agent = await agent(actuator, decision)
    _ = await agent.run(request: "Öffne Notizen und erstelle eine Notiz")
    guard let first = await choiceRequests(decision).first,
          case .choice(let options)? = first.questions.first(where: { $0.id == HandRouting.choiceID })?.kind else {
      Issue.record("Expected a hand choice after the start")
      return
    }
    let openLabel = StateComposer.actionSummary(Action(kind: .openApp, appName: "Notizen"))
    #expect(!options.contains { $0.description == openLabel })
  }
}

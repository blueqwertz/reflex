import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// Jev's names (app, site, address) come from the user's request when it is given. The current
/// step's wording may name something else (a later step, an old search), and it is ignored then.
@Suite struct HandRoutingRequestSourceTests {
  private let caps = DecisionCapabilities(questionKinds: ["choice", "score", "yesNo"], maxChoiceOptions: 255,
    maxScoreLevels: 10, supportsImages: false, imageSideRange: 280...1568)

  private func routing(intent: String, request: String?, apps: [String] = ["Spotify", "Preview"]) -> HandRouting {
    let step = Step(id: "hand", intent: intent, action: Action(kind: .delegate),
      postcondition: "The requested result is visible: \(intent)", risk: .none)
    return HandRouting(step: step, observation: nil, candidates: nil, apps: apps, earlier: [],
      capabilities: caps, initial: true, loop: true, userRequest: request)
  }

  private func openedApps(_ hand: HandRouting) -> [String] {
    hand.actions.compactMap { $0.action.kind == .openApp ? $0.action.appName : nil }
  }

  private func openedURLs(_ hand: HandRouting) -> [String] {
    hand.actions.compactMap { $0.action.kind == .openURL ? $0.action.url : nil }
  }

  @Test func appNamedByTheRequestIsOfferedEvenWhenTheStepDoesNotNameIt() {
    let fromRequest = routing(intent: "Bob Marley suchen", request: "spotify öffnen und bob marley abspielen")
    #expect(openedApps(fromRequest) == ["Spotify"])
    #expect(openedApps(routing(intent: "Bob Marley suchen", request: nil)).isEmpty)
  }

  @Test func staleStepWordingDoesNotAddAnotherSite() {
    // The request names canvas; the step still mentions orf.at from an earlier plan.
    let hand = routing(intent: "Auf orf.at den Artikel öffnen", request: "öffne canvas wu")
    #expect(openedURLs(hand).isEmpty)
    // Without the request, the step's own address is the only source.
    #expect(openedURLs(routing(intent: "Auf orf.at den Artikel öffnen", request: nil)) == ["https://orf.at"])
  }

  @Test func explicitAddressOfTheRequestIsUsedForALaterStep() {
    let hand = routing(intent: "Ersten Artikel öffnen", request: "öffne orf.at und dort den ersten artikel")
    #expect(openedURLs(hand) == ["https://orf.at"])
  }

  @Test func emptyRequestFallsBackToTheStep() {
    #expect(openedURLs(routing(intent: "Öffne orf.at", request: "")) == ["https://orf.at"])
  }
}

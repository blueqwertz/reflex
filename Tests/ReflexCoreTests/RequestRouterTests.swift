import Foundation
import Testing

@testable import ReflexCore

private actor FixedAnswer: DecisionModel {
  nonisolated let descriptor = ModelDescriptor(role: .decision, provider: "fake", modelId: "fake-jev")
  nonisolated let capabilities = DecisionCapabilities(
    questionKinds: ["yesNo"], maxChoiceOptions: 255, maxScoreLevels: 10, supportsImages: false,
    imageSideRange: 280...1568)
  let probability: Double
  private(set) var states: [String] = []

  init(_ probability: Double) { self.probability = probability }

  func decide(_ request: DecisionRequest) async throws -> DecisionResult {
    states.append(request.state)
    return DecisionResult(
      answers: [RequestRouter.questionID: .yesNo(probability: probability)], answeredBy: "fake", usage: nil,
      latency: .zero)
  }
}

@Suite struct RequestRouterTests {
  @Test func commandsSkipTheClassifier() {
    #expect(RequestRouter.looksLikeCommand("öffne orf.at"))
    #expect(RequestRouter.looksLikeCommand("Bitte schreib Lion eine Nachricht"))
    #expect(RequestRouter.looksLikeCommand("Kannst du öffnen, was ich gestern hatte"))
    #expect(!RequestRouter.looksLikeCommand("Wie wird das Wetter morgen?"))
    #expect(!RequestRouter.looksLikeCommand("Was ist die Hauptstadt von Peru"))
  }

  @Test func answersOnlyWhenSystemOneIsSure() async {
    #expect(await RequestRouter.route("Wie wird das Wetter morgen?", frontmostApp: nil, decision: FixedAnswer(0.93)) == .answer)
    #expect(await RequestRouter.route("Wie wird das Wetter morgen?", frontmostApp: nil, decision: FixedAnswer(0.5)) == .task)
    // A command never asks System 1.
    let fake = FixedAnswer(0.99)
    #expect(await RequestRouter.route("öffne orf.at", frontmostApp: nil, decision: fake) == .task)
    #expect(await fake.states.isEmpty)
  }

  @Test func followUpsCarryThePreviousQuestion() async {
    let fake = FixedAnswer(0.9)
    let history = [ChatTurn(question: "Wie wird das Wetter morgen?", answer: "Bewölkt, 4 °C.")]
    _ = await RequestRouter.route("und in Berlin?", frontmostApp: "Chrome", history: history, decision: fake)
    let state = await fake.states.first ?? ""
    #expect(state.contains("und in Berlin?"))
    #expect(state.contains("Wie wird das Wetter morgen?"))
    #expect(state.contains("Frontmost app: Chrome"))
  }
}

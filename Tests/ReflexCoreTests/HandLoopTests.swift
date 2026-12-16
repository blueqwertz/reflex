import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// System 1 first: Jev works through a multi-part request one action at a time and hands over
/// to System 2 only when unsure, when it rates the task hard, or in a loop.
struct HandLoopTests {
  private func choice(_ label: String, confidence: Double = 0.97) -> Answer {
    .choice(choice: label, confidence: confidence, probabilities: [label: confidence])
  }

  @Test func multiStepRequestRunsWithoutAPlan() async throws {
    let brain = FakeReasoning(plan: Plan(goal: "g", steps: [typeText()]))
    let h = Harness(reasoning: brain)
    // a4 = press "Neue Notiz", a1 = scroll down.
    await h.decision.set(hand: [choice("a4"), choice("a1")])
    await h.decision.set(reached: [0.1, 0.96])
    let result = await h.orchestrator.run(request: "Neue Notiz anlegen und dann nach unten scrollen")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 0)
    #expect(await brain.planContexts.isEmpty)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press, .scroll])
    let turns = await h.decision.requests.filter { $0.questions.contains { $0.id == HandRouting.choiceID } }
    #expect(turns.count == 3)
    #expect(!turns[0].questions.contains { $0.id == HandRouting.reachedID })
    #expect(turns[1].state.contains("Already done for this objective"))
  }

  @Test func aRepeatedActionOnAnUnchangedScreenHandsOverWithProgress() async throws {
    let brain = FakeReasoning(plan: Plan(goal: "g", steps: [typeText()]))
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: [choice("a4"), choice("a4")])
    await h.decision.set(reached: [0.1])
    let result = await h.orchestrator.run(request: "Neue Notiz anlegen und Milch hineinschreiben")
    #expect(result.outcome == .succeeded)
    let context = try #require(await brain.planContexts.first)
    #expect(context.earlier.contains { $0.contains("Already done") && $0.contains("press the element") })
    #expect(await h.actuator.commands.map(\.action.kind) == [.press, .type])
  }

  @Test func jevCanHaveTextWrittenAndTypeIt() async throws {
    let brain = FakeReasoning()
    let h = Harness(reasoning: brain)
    // a4 = press "Neue Notiz", a5 = press the text area, a6 = AI-written text into it.
    await h.decision.set(hand: [choice("a6")])
    let result = await h.orchestrator.run(request: "Schreib eine kurze Zusammenfassung in die Notiz")
    #expect(result.outcome == .succeeded)
    let routing = try #require(await h.decision.requests.first { $0.questions.contains { $0.id == HandRouting.choiceID } })
    guard case .choice(let options)? = routing.questions.first?.kind else {
      Issue.record("Expected a choice")
      return
    }
    #expect(options.first { $0.label == "a6" }?.description?.contains("AI model write") == true)
    let typed = try #require(await h.actuator.commands.first { $0.action.kind == .type || $0.action.kind == .setValue })
    #expect((typed.action.text ?? typed.action.value) == "Kurz: Österreich will wieder Strom exportieren.")
    #expect(await brain.generationRequests.count == 1)
    #expect(await brain.planContexts.isEmpty)
  }

  @Test func unsureNextActionHandsOverAfterProgress() async throws {
    let brain = FakeReasoning(plan: Plan(goal: "g", steps: [typeText()]))
    let h = Harness(reasoning: brain)
    await h.decision.set(hand: [choice("a4"), .choice(choice: "a1", confidence: 0.5, probabilities: ["a1": 0.5, "a0": 0.4])])
    await h.decision.set(reached: [0.1])
    let result = await h.orchestrator.run(request: "Neue Notiz anlegen und Milch hineinschreiben")
    #expect(result.outcome == .succeeded)
    #expect(await brain.planContexts.count == 1)
    #expect(await h.actuator.commands.map(\.action.kind) == [.press, .type])
  }

  @Test func spokenDomainsAndEdgeKeys() {
    #expect(HandRouting.spokenDomain(in: "orf at öffnen") == "https://orf.at")
    #expect(HandRouting.spokenDomain(in: "öffne derstandard punkt at") == "https://derstandard.at")
    #expect(HandRouting.spokenDomain(in: "öffne Notizen") == nil)
    #expect(HandRouting.edgeKeys(in: "den Beitrag ganz runter scrollen").map(\.0) == ["cmd+down"])
    #expect(HandRouting.edgeKeys(in: "ganz nach oben").map(\.0) == ["cmd+up"])
  }
}

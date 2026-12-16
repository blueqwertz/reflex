import AIComputerDriverKit
import Testing
@testable import ReflexCore

@Suite struct DraftPolicyTests {
  let request = "Öffne ORF News und fasse den ersten Artikel zusammen, bereite dann eine WhatsApp an Lion vor, schick aber nicht ab"

  @Test func noSubmissionEvenAfterPlanRepair() throws {
    let policy = try #require(DraftPolicy(request))
    #expect(policy.allowsHand)
    #expect(DraftPolicy("Kauf es, aber nicht senden")?.allowsHand == false)
    #expect(DraftPolicy("Sende eine Nachricht") == nil)
    for action in [Action(kind: .key, keys: "return"), .type("Hallo\n"), .type("Hallo⏎"),
                   Action(kind: .terminal, text: "send"), Action(kind: .openURL, url: "whatsapp://send")] {
      #expect(!policy.allows(Step(id: "s", intent: "test", action: action, postcondition: "-")))
    }
    let send = DriverElement(index: 3, role: "AXButton", label: "Send")
    #expect(!DraftPolicy.safePress(.element(snapshotId: "s", element: send)))
    #expect(!DraftPolicy.safePress(.none))
  }

  @Test(arguments: [false, true])
  func articleToDraftRejectsDuplicatedText(duplicate: Bool) async throws {
    let brain = FakeReasoning()
    let h = Harness(reasoning: brain)
    let message = "Laut ORF fiel das Einkommen der Landwirtschaft um rund ein Drittel."
    await brain.set(generated: message)
    await h.decision.set(grounding: .choice(choice: "e2", confidence: 1, probabilities: ["e2": 1]))
    // Article, destination launch, composer before write, exact or corrupt readback.
    await h.perceiver.simulateDraft(["", "", "", "", duplicate ? message + message : message])
    let plan = Plan(goal: request, steps: [
      Step(id: "summary", intent: "Artikel lesen", action: Action(kind: .generate, text: "Fasse zusammen", value: "article"), postcondition: "-"),
      Step(id: "app", intent: "WhatsApp öffnen", action: Action(kind: .openApp, bundleId: "net.whatsapp.WhatsApp", appName: "WhatsApp"), postcondition: "offen"),
      Step(id: "draft", intent: "Entwurf", action: Action(kind: .generate, text: "Formuliere {{article}}", value: "draft"), postcondition: "-"),
      Step(id: "write", intent: "Entwurf einsetzen", action: .type("{{draft}}"), target: TargetSpec(description: "Compose message"), postcondition: "Entwurf")
    ])
    let result = await h.orchestrator.run(plan: plan, request: request)
    #expect(result.stats.succeeded == !duplicate)
    let commands = await h.actuator.commands
    #expect(commands.map(\.action.kind) == [.openApp, .type])
    #expect(commands.last?.action.text == message)
    let rewrite = try #require(await brain.generationRequests.last)
    #expect(rewrite.content.isEmpty && rewrite.screenshot == nil)
    #expect(rewrite.instruction == "Formuliere " + message)
  }

  @Test func selectedChatSkipsPressAndStillVerifiesReply() async {
    let request = "Öffne WhatsApp und bereite eine kurze Antwort an Lion auf seine letzte Nachricht vor. Sende sie nicht"
    let brain = FakeReasoning()
    let h = Harness(reasoning: brain)
    let message = "Ja, passt für mich!"
    await brain.set(generated: message)
    await h.decision.set(grounding: .choice(choice: "e2", confidence: 1, probabilities: ["e2": 1]))
    await h.perceiver.simulateDraft(["", "", "", "", "", "", message])
    let plan = Plan(goal: request, steps: [
      Step(id: "app", intent: "WhatsApp öffnen", action: Action(kind: .openApp,
        bundleId: "net.whatsapp.WhatsApp", appName: "WhatsApp"), postcondition: "offen"),
      Step(id: "chat", intent: "Chat mit Lion öffnen", action: .press,
        target: TargetSpec(description: "Kontakt-Eintrag „Lion“ in der Chatliste links", textHints: ["Lion"]),
        postcondition: "Der Chat ist geöffnet und im Chatkopf steht „Lion“."),
      Step(id: "reply", intent: "Antwort formulieren", action: Action(kind: .generate,
        text: "Antworte auf die letzte Nachricht", value: "reply"), postcondition: "Antwort liegt vor"),
      Step(id: "write", intent: "Antwort als Entwurf ins Nachrichtenfeld einsetzen, nicht absenden",
        action: Action(kind: .delegate, text: "{{reply}}"),
        target: TargetSpec(description: "Eingabefeld für neue Nachrichten unten im Chatfenster",
          roleHint: "AXTextArea", textHints: ["Nachricht", "schreiben"]), postcondition: "Entwurf")
    ])
    let result = await h.orchestrator.run(plan: plan, request: request)
    #expect(result.stats.succeeded)
    let queries = await h.decision.requests
    #expect(queries.contains { $0.questions.contains { $0.id == "recipient" } })
    #expect(!queries.contains { $0.state.contains("Current step: Chat mit Lion öffnen") })
    let commands = await h.actuator.commands
    #expect(commands.map(\.action.kind) == [.openApp, .type])
    #expect(commands.last?.action.text == message)
  }

  @Test func emptyPlanCannotClaimDraftSuccess() async {
    let h = Harness()
    let plan = Plan(goal: request, steps: [Step(id: "s", intent: "anzeigen", action: Action(kind: .show, text: "ok"), postcondition: "-")])
    let result = await h.orchestrator.run(plan: plan, request: request)
    #expect(!result.stats.succeeded)
  }
}

import Foundation
import Testing

@testable import ReflexCore

/// `generate` steps: variables in instructions, literal values, and replies that are not stored.
@Suite struct GenerationPipelineTests {
  static let germanNotice = "Die Zusammenfassung ist leer – ich habe keinen Artikelinhalt zum Zusammenfassen."
  static let summary = "Kurz: Österreich will wieder Strom exportieren."

  // MARK: - Replies

  @Test func germanNoContentReplyIsRejected() {
    #expect(GenerationPipeline.accept(Self.germanNotice) == .failure(.missingContent))
    #expect(GenerationPipeline.isMissingContent(Self.germanNotice))
  }

  @Test func emptyAndWhitespaceRepliesAreRejected() {
    #expect(GenerationPipeline.accept("") == .failure(.empty))
    #expect(GenerationPipeline.accept(" \n\t ") == .failure(.empty))
  }

  @Test func bareNoneAndErrorRepliesAreRejected() {
    for reply in ["NONE", "(none)", "n/a", "null", "Error: timeout", "Fehler beim Laden", "I cannot access the article."] {
      #expect(GenerationPipeline.isMissingContent(reply), "\(reply)")
    }
  }

  @Test func realTextIsKeptAndTrimmed() {
    #expect(GenerationPipeline.accept("  \(Self.summary)\n") == .success(Self.summary))
    // Ordinary text that mentions emptiness or a refusal in passing is not a notice.
    #expect(GenerationPipeline.accept("Der Ordner ist leer.") == .success("Der Ordner ist leer."))
    #expect(GenerationPipeline.accept("Leider kann ich nicht kommen, danke für die Einladung.").isSuccess)
    #expect(GenerationPipeline.accept("Sorry for the delay, the report is attached.").isSuccess)
  }

  @Test func longRepliesAreNeverNotices() {
    let long = String(repeating: "Die Zusammenfassung ist leer, schreibe aber trotzdem weiter. ", count: 10)
    #expect(!GenerationPipeline.isMissingContent(long))
  }

  // MARK: - Placeholders

  @Test func placeholdersAreReadInOrderWithoutEmptyNames() {
    #expect(GenerationPipeline.placeholders(in: "{{a}} und {{ b }}") == ["a", "b"])
    #expect(GenerationPipeline.placeholders(in: "kein {{offen") == [])
  }

  @Test func substitutionIsOnePassAndValuesStayLiteral() throws {
    let values = ["a": "{{b}}", "b": "BOOM"]
    let filled = try GenerationPipeline.substitute("x {{a}} y {{b}}") { values[$0] ?? "" }
    #expect(filled == "x {{b}} y BOOM")
  }

  @Test func substitutionStopsAtUnknownNames() {
    #expect(throws: Orchestrator.MissingGeneratedText.self) {
      _ = try GenerationPipeline.substitute("{{nope}}") { name in
        throw Orchestrator.MissingGeneratedText(name: name)
      }
    }
  }

  @Test func literalTextLosesItsPlaceholders() {
    let literal = GenerationPipeline.literal("Bitte {{summary}} und {{{x}}}")
    #expect(GenerationPipeline.placeholders(in: literal).isEmpty)
    #expect(literal.contains("summary"))
  }

  // MARK: - Orchestrator

  @Test func generateThenGenerateThenTypeFillsTheInstruction() async throws {
    let reasoning = FakeReasoning()
    let decision = ScriptedDecision()
    await decision.set(post: [(0.95, 0.0, "done")])
    let h = Harness(decision: decision, reasoning: reasoning)
    let plan = Plan(goal: "g", steps: [
      Step(id: "g1", intent: "Zusammenfassen", action: Action(kind: .generate, text: "Fasse zusammen", value: "summary"), postcondition: "-"),
      Step(id: "g2", intent: "Übersetzen", action: Action(kind: .generate, text: "Übersetze {{summary}} ins Englische", value: "translation"), postcondition: "-"),
      Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{translation}}"), postcondition: "-"),
    ])
    let result = await h.orchestrator.run(plan: plan, request: "Fasse und übersetze")
    #expect(result.outcome == .succeeded)
    let requests = await reasoning.generationRequests
    #expect(requests.count == 2)
    // The second instruction has the first result in it; the result name stays a name.
    #expect(requests[1].instruction == "Übersetze \(Self.summary) ins Englische")
    // A variable-only rewrite gets no screen, app, screenshot or user request.
    #expect(requests[1].app == nil)
    #expect(requests[1].windowTitle == nil)
    #expect(requests[1].content.isEmpty)
    #expect(requests[1].screenshot == nil)
    #expect(requests[1].userRequest.isEmpty)
    #expect(await h.presenter.answers.last == Self.summary)
  }

  @Test func germanNoContentReplyIsNotStoredOrShown() async throws {
    let reasoning = FakeReasoning()
    await reasoning.set(generated: Self.germanNotice)
    let h = Harness(reasoning: reasoning)
    let plan = Plan(goal: "g", steps: [
      Step(id: "g1", intent: "Zusammenfassen", action: Action(kind: .generate, text: "Fasse zusammen", value: "summary"), postcondition: "-"),
      Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{summary}}"), postcondition: "-"),
    ])
    let result = await h.orchestrator.run(plan: plan, request: "Fasse zusammen")
    guard case .failed(let why) = result.outcome else {
      Issue.record("expected a failed task, got \(result.outcome)")
      return
    }
    #expect(why.hasPrefix("no usable text for summary"))
    #expect(await h.presenter.answers.isEmpty)
  }

  @Test func generatedTextIsInsertedLiterallyNotRescanned() async throws {
    let reasoning = FakeReasoning()
    await reasoning.set(generated: "{{summary}} bleibt Text")
    let decision = ScriptedDecision()
    await decision.set(post: [(0.95, 0.0, "done")])
    let h = Harness(decision: decision, reasoning: reasoning)
    let plan = Plan(goal: "g", steps: [
      Step(id: "g1", intent: "Zusammenfassen", action: Action(kind: .generate, text: "Fasse zusammen", value: "summary"), postcondition: "-"),
      Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{summary}}"), postcondition: "-"),
    ])
    let result = await h.orchestrator.run(plan: plan, request: "x")
    #expect(result.outcome == .succeeded)
    #expect(await h.presenter.answers == ["{{summary}} bleibt Text"])
  }

  @Test func resultNameIsNeverFilledIntoGenerateSteps() async throws {
    let h = Harness(reasoning: FakeReasoning())
    let step = Step(id: "g1", intent: "x", action: Action(kind: .generate, text: "Fasse {{a}} zusammen", value: "{{b}}"), postcondition: "-")
    let filled = try await h.orchestrator.fillingGenerated(step)
    #expect(filled == step)
  }

  @Test func unknownDependencyThrowsBeforeAnyStepRuns() async throws {
    let h = Harness(reasoning: FakeReasoning())
    let step = Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{nope}}"), postcondition: "-")
    await #expect(throws: Orchestrator.MissingGeneratedText.self) {
      _ = try await h.orchestrator.fillingGenerated(step)
    }
  }
}

extension Result {
  fileprivate var isSuccess: Bool {
    if case .success = self { return true }
    return false
  }
}

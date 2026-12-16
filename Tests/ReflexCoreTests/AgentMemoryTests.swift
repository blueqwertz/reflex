import Foundation
import Testing

@testable import ReflexCore

/// The agent's memory: lessons from repairs and "merk dir …" notes reach later prompts.
@Suite struct AgentMemoryTests {
  static let lesson = "Canvas WU ist die Website canvas.wu.ac.at, nicht die App Canvas."

  static func repairedRun(memory: AgentMemory, post: [(Double, Double, String)]) async -> TaskResult {
    let decision = ScriptedDecision()
    await decision.set(post: post)
    let fixed = Step(
      id: "s1b", intent: "Canvas WU öffnen", action: Action(kind: .openURL, url: "https://canvas.wu.ac.at"),
      postcondition: "Canvas WU ist offen.")
    let reasoning = FakeReasoning(patches: [PlanPatch(decision: .patch, fromStepId: "s1", steps: [fixed], lesson: lesson)])
    let h = Harness(decision: decision, reasoning: reasoning, memory: memory)
    return await h.orchestrator.run(plan: Plan(goal: "g", steps: [pressNewNote()]), request: "Öffne Canvas WU")
  }

  @Test func successfulRepairStoresOnlyObservedSiteMapping() async throws {
    let memory = AgentMemory(url: nil)
    let result = await Self.repairedRun(memory: memory, post: [(0.1, 0.0, "escalate"), (0.95, 0.0, "done")])
    #expect(result.outcome == .succeeded)
    let fact = try #require(Orchestrator.siteLesson(request: "Öffne Canvas WU", opened: ["https://canvas.wu.ac.at"]))
    #expect(await memory.all().map(\.text) == [fact])

    let planner = FakeReasoning(plan: PlannerTests.plan, modelId: "fast")
    let next = Harness(reasoning: FakeReasoning(plan: PlannerTests.plan), planner: planner, memory: memory)
    _ = await next.orchestrator.run(request: "canvas wu öffnen")
    let context = try #require(await planner.planContexts.first)
    #expect(context.memories == [fact])
  }

  @Test func lessonIsDroppedWhenTheTaskFails() async throws {
    let memory = AgentMemory(url: nil)
    let result = await Self.repairedRun(memory: memory, post: [(0.1, 0.0, "escalate"), (0.1, 0.0, "escalate")])
    #expect(result.outcome != .succeeded)
    #expect(await memory.all().isEmpty)
  }

  @Test func rememberOnlyPlanSucceedsAndSaves() async throws {
    let memory = AgentMemory(url: nil)
    let plan = Plan(goal: "Merken", steps: [], remember: ["Mein Lieblingsbrowser ist Arc."])
    let h = Harness(reasoning: FakeReasoning(plan: plan), memory: memory)
    let result = await h.orchestrator.run(request: "Merk dir, dass mein Lieblingsbrowser Arc ist")
    #expect(result.outcome == .succeeded)
    #expect(await memory.all().map(\.text) == ["Mein Lieblingsbrowser ist Arc."])
    #expect(await h.presenter.statuses.last?.target == StatusText(language: "de").remembered)
  }

  @Test func duplicatesAreIgnoredAndRelevantNotesComeFirst() async throws {
    let memory = AgentMemory(url: nil)
    #expect(await memory.add("Mail: Senden mit cmd+shift+d."))
    #expect(await memory.add(Self.lesson))
    #expect(await memory.add("  mail:  senden mit CMD+SHIFT+D ") == false)
    #expect(await memory.all().count == 2)
    #expect(await memory.relevant(to: "Öffne Canvas WU", app: nil, limit: 1) == [Self.lesson])
  }

  @Test func notesSurviveAReload() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("memory.json")
    await AgentMemory(url: url).add(Self.lesson, app: "Safari")
    let reloaded = await AgentMemory(url: url).all()
    #expect(reloaded.map(\.text) == [Self.lesson])
    #expect(reloaded.first?.app == "Safari")
  }
}

/// Dictation cleanup: a correction is taken, an answer or a rewrite is not.
@Suite struct TranscriptCleanupTests {
  struct Fixed: TranscriptCleaning {
    let reply: String
    func clean(_ transcript: String, hints: TranscriptHints) async throws -> String { reply }
  }
  struct Failing: TranscriptCleaning {
    func clean(_ transcript: String, hints: TranscriptHints) async throws -> String { throw CancellationError() }
  }

  @Test func correctionIsTaken() async {
    let out = await TranscriptCleanup.run(Fixed(reply: "Öffne orf.at"), transcript: "Öffne oif.at", hints: TranscriptHints())
    #expect(out == "Öffne orf.at")
  }

  @Test func answerOrRewriteIsRejected() async {
    let original = "Öffne orf.at"
    let answer = "Klar, ich öffne jetzt die Website des ORF im Browser für dich, einen Moment bitte."
    #expect(await TranscriptCleanup.run(Fixed(reply: answer), transcript: original, hints: TranscriptHints()) == original)
    #expect(await TranscriptCleanup.run(Fixed(reply: ""), transcript: original, hints: TranscriptHints()) == original)
    #expect(await TranscriptCleanup.run(Failing(), transcript: original, hints: TranscriptHints()) == original)
  }

  @Test func fillerRemovalPasses() {
    let original = "Äh, öffne bitte ähm die Notizen App und leg eine neue Notiz an"
    let cleaned = "Öffne bitte die Notizen-App und leg eine neue Notiz an."
    #expect(TranscriptCleanup.accept(original: original, cleaned: cleaned) == cleaned)
  }
}

/// generate writes text from the window with the reasoning model; later steps use {{name}}.
@Suite struct GenerateStepTests {
  @Test func generatedTextIsShownAndTyped() async throws {
    let reasoning = FakeReasoning()
    let decision = ScriptedDecision()
    await decision.set(post: [(0.95, 0.0, "done")])
    let h = Harness(decision: decision, reasoning: reasoning)
    let plan = Plan(goal: "g", steps: [
      Step(id: "g1", intent: "Zusammenfassen", action: Action(kind: .generate, text: "Fasse zusammen", value: "summary"), postcondition: "-"),
      Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{summary}}"), postcondition: "-"),
    ])
    let result = await h.orchestrator.run(plan: plan, request: "Fasse die erste Story zusammen")
    #expect(result.outcome == .succeeded)
    #expect(await h.presenter.answers == ["Kurz: Österreich will wieder Strom exportieren."])
    let request = try #require(await reasoning.generationRequests.first)
    #expect(request.instruction == "Fasse zusammen")
    #expect(request.userRequest == "Fasse die erste Story zusammen")
  }

  @Test func unknownPlaceholderFails() async throws {
    let h = Harness(reasoning: FakeReasoning())
    let plan = Plan(goal: "g", steps: [Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{nope}}"), postcondition: "-")])
    let result = await h.orchestrator.run(plan: plan, request: "x")
    #expect(result.outcome == .failed("no generated text named nope"))
  }

  @Test func generateNeedsInstructionAndName() {
    #expect(throws: PlanValidationError.self) { try Action(kind: .generate, text: "x").validate() }
    #expect(throws: PlanValidationError.self) { try Action(kind: .show).validate() }
  }
}

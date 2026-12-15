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

  @Test func lessonFromASuccessfulRepairIsSavedAndPlannedWith() async throws {
    let memory = AgentMemory(url: nil)
    let result = await Self.repairedRun(memory: memory, post: [(0.1, 0.0, "escalate"), (0.95, 0.0, "done")])
    #expect(result.outcome == .succeeded)
    #expect(await memory.all().map(\.text) == [Self.lesson])

    let planner = FakeReasoning(plan: PlannerTests.plan, modelId: "fast")
    let next = Harness(reasoning: FakeReasoning(plan: PlannerTests.plan), planner: planner, memory: memory)
    _ = await next.orchestrator.run(request: "canvas wu öffnen")
    let context = try #require(await planner.planContexts.first)
    #expect(context.memories == [Self.lesson])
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

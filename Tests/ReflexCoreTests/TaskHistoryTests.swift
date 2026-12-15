import Foundation
import Testing

@testable import ReflexCore

@Suite struct TaskHistoryTests {
  let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func foldsEntriesPerTaskNewestFirst() {
    let entries = [
      DecisionLogEntry(time: t0, taskId: "a", kind: .reasoning, phase: "plan", role: .reasoning, provider: "anthropic", modelId: "m-plan"),
      DecisionLogEntry(time: t0 + 1, taskId: "a", kind: .decision, phase: "pre", role: .decision, provider: "typesafe", modelId: "jev"),
      DecisionLogEntry(time: t0 + 2, taskId: "a", kind: .escalation, stepId: "s1", reason: "ambiguous"),
      DecisionLogEntry(time: t0 + 3, taskId: "a", kind: .decision, phase: "post", role: .decision, provider: "typesafe", modelId: "jev"),
      DecisionLogEntry(time: t0 + 10, taskId: "b", kind: .decision, provider: "typesafe", modelId: "jev"),
      DecisionLogEntry(
        time: t0 + 4, taskId: "a", kind: .task, detail: "succeeded",
        stats: TaskStats(request: "Neue Notiz", succeeded: true, outcome: "succeeded", durationSeconds: 4,
          decisionCalls: 2, reasoningCalls: 1, stepsDone: 2, escalations: ["ambiguous"])),
    ]
    let items = TaskHistory.summarize(entries)
    #expect(items.map(\.id) == ["b", "a"])
    let a = items[1]
    #expect(a.request == "Neue Notiz")
    #expect(a.succeeded)
    #expect(a.outcome == "succeeded")
    #expect(a.durationSeconds == 4)
    #expect(a.decisionCalls == 2 && a.reasoningCalls == 1)
    #expect(a.escalations == ["ambiguous"])
    #expect(a.models == ["anthropic:m-plan", "typesafe:jev"])
    #expect(a.ended == t0 + 4)
    // A task without a task line (still running or crashed).
    #expect(items[0].outcome == nil)
    #expect(items[0].decisionCalls == 1)
  }

  @Test func loadSkipsBrokenLines() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reflex-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let entry = DecisionLogEntry(time: t0, taskId: "x", kind: .task, detail: "stopped")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    var data = try encoder.encode(entry)
    data.append(contentsOf: Array("\n{broken\n".utf8))
    try data.write(to: dir.appendingPathComponent(DecisionLog.fileName(for: t0)))
    let items = TaskHistory.load(directory: dir)
    #expect(items.map(\.id) == ["x"])
    #expect(items[0].outcome == "stopped")
  }

  @Test func modelChoices() {
    #expect(ModelChoice("anthropic:claude-x") == ModelChoice(provider: "anthropic", modelId: "claude-x"))
    #expect(ModelChoice("ollama:llama:8b")?.modelId == "llama:8b")
    #expect(ModelChoice("nocolon") == nil)
    #expect(ModelChoice(":x") == nil)

    let current = ReflexSettings.defaultReasoning
    let same = current.switching(to: ModelChoice(provider: "anthropic", modelId: "other"))
    #expect(same.modelId == "other" && same.endpoint == current.endpoint && same.parameters == current.parameters)
    let other = current.switching(to: ModelChoice(provider: "acme", modelId: "m"))
    #expect(other.endpoint == nil && other.parameters.isEmpty)
    let templated = ReflexSettings.defaultDecision.switching(to: ModelChoice(provider: "anthropic", modelId: "m"), template: current)
    #expect(templated.endpoint == current.endpoint && templated.modelId == "m")

    var settings = ReflexSettings()
    settings.reasoning.modelId = "hand-typed"
    let choices = settings.choices(for: "reasoning", current: settings.reasoning)
    #expect(choices.last == ModelChoice(provider: "anthropic", modelId: "hand-typed"))
    #expect(choices.count == (settings.offeredModels["reasoning"]?.count ?? 0) + 1)
  }
}

import Foundation
import Testing

@testable import ReflexCore

/// Phase 7: fast planner, fallback to System 2, risky requests, plan cache.
@Suite struct PlannerTests {
  static let plan = Plan(goal: "Notiz", steps: [pressNewNote()])

  @Test func fastPlannerPlansAndSystem2IsNotCalled() async throws {
    let planner = FakeReasoning(plan: Self.plan, modelId: "fast")
    let reasoning = FakeReasoning(plan: Self.plan)
    let h = Harness(reasoning: reasoning, planner: planner)
    let result = await h.orchestrator.run(request: "Leg eine Notiz an")
    #expect(result.outcome == .succeeded)
    #expect(await planner.planContexts.count == 1)
    #expect(await reasoning.planContexts.isEmpty)
  }

  @Test func failingPlannerFallsBackToSystem2() async throws {
    let planner = FakeReasoning(plan: nil, modelId: "fast")
    let reasoning = FakeReasoning(plan: Self.plan)
    let h = Harness(reasoning: reasoning, planner: planner)
    let result = await h.orchestrator.run(request: "Leg eine Notiz an")
    #expect(result.outcome == .succeeded)
    #expect(await planner.planContexts.count == 1)
    #expect(await reasoning.planContexts.count == 1)
  }

  /// Stop during the planner call: URLSession reports it as URLError(.cancelled). The task stops;
  /// System 2 must not plan instead.
  @Test func stopDuringPlanningDoesNotFallBack() async throws {
    let planner = CancelledPlanner()
    let reasoning = FakeReasoning(plan: Self.plan)
    let h = Harness(reasoning: reasoning, planner: planner)
    let orchestrator = h.orchestrator
    let task = Task { await orchestrator.run(request: "Leg eine Notiz an") }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    let result = await task.value
    #expect(result.outcome == .stopped)
    #expect(await reasoning.planContexts.isEmpty)
  }

  @Test func plannerAloneFailsWithItsError() async throws {
    let h = Harness(planner: FakeReasoning(plan: nil, modelId: "fast"))
    let result = await h.orchestrator.run(request: "Leg eine Notiz an")
    guard case .failed(let why) = result.outcome else {
      Issue.record("expected failure")
      return
    }
    #expect(why.contains("planning"))
  }

  @Test func riskyRequestSkipsTheFastPlanner() async throws {
    let planner = FakeReasoning(plan: Self.plan, modelId: "fast")
    let reasoning = FakeReasoning(plan: Self.plan)
    let h = Harness(reasoning: reasoning, planner: planner)
    _ = await h.orchestrator.run(request: "Lösche die Notiz Einkauf")
    #expect(await planner.planContexts.isEmpty)
    #expect(await reasoning.planContexts.count == 1)
  }

  @Test func irreversibleFastPlanIsReplannedBySystem2() async throws {
    var risky = pressNewNote()
    risky.risk = .irreversible
    let planner = FakeReasoning(plan: Plan(goal: "g", steps: [risky]), modelId: "fast")
    let reasoning = FakeReasoning(plan: Self.plan)
    let h = Harness(reasoning: reasoning, planner: planner)
    let result = await h.orchestrator.run(request: "Mach die Notiz fertig")
    #expect(result.outcome == .succeeded)
    #expect(await reasoning.planContexts.count == 1)
    #expect(result.plan == Self.plan)
  }

  @Test func successfulPlanIsCachedAndReusedWithoutAModel() async throws {
    let cache = PlanCache(url: nil)
    let planner = FakeReasoning(plan: Self.plan, modelId: "fast")
    let first = Harness(planner: planner, planCache: cache)
    #expect(await first.orchestrator.run(request: "Neue Notiz!").outcome == .succeeded)
    #expect(await cache.count == 1)

    let second = Harness(planner: planner, planCache: cache)
    let result = await second.orchestrator.run(request: "  neue   notiz ")
    #expect(result.outcome == .succeeded)
    #expect(result.stats.reasoningCalls == 0)
    #expect(await planner.planContexts.count == 1)
  }

  @Test func cacheIsOffWhenTheSettingIsOff() async throws {
    let cache = PlanCache(url: nil)
    var settings = ReflexSettings()
    settings.planCache = false
    let h = Harness(settings: settings, planner: FakeReasoning(plan: Self.plan, modelId: "fast"), planCache: cache)
    _ = await h.orchestrator.run(request: "Neue Notiz")
    #expect(await cache.count == 0)
  }

  @Test func failingCachedPlanIsDropped() async throws {
    let cache = PlanCache(url: nil)
    let perceiver = FakePerceiver()
    let key = PlanCache.Key(request: "Neue Notiz", bundleId: await perceiver.frontmostApp()?.bundleId)
    await cache.store(Self.plan, for: key)
    let decision = ScriptedDecision()
    await decision.set(post: [(0.1, 0.0, "escalate")])
    let h = Harness(perceiver: perceiver, decision: decision, planCache: cache)
    let result = await h.orchestrator.run(request: "Neue Notiz")
    #expect(result.outcome != .succeeded)
    #expect(await cache.count == 0)
  }

  @Test func cacheKeepsOnlyReversiblePlansAndEvictsTheOldest() async throws {
    var risky = pressNewNote()
    risky.risk = .irreversible
    #expect(!PlanCache.cacheable(Plan(goal: "g", steps: [risky])))
    let cache = PlanCache(url: nil, capacity: 2)
    for i in 0..<3 { await cache.store(Self.plan, for: .init(request: "r\(i)", bundleId: "b")) }
    #expect(await cache.count == 2)
    #expect(await cache.plan(for: .init(request: "r0", bundleId: "b")) == nil)
  }

  @Test func cachePersists() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("plan-cache-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    await PlanCache(url: url).store(Self.plan, for: .init(request: "Neue Notiz", bundleId: "com.apple.Notes"))
    let again = await PlanCache(url: url).plan(for: .init(request: "neue notiz.", bundleId: "com.apple.Notes"))
    #expect(again == Self.plan)
  }

  @Test func riskyWords() {
    #expect(RiskyRequest.matches("Schick Anna die Datei"))
    #expect(RiskyRequest.matches("Mail an Tim senden"))
    #expect(RiskyRequest.matches("delete the file"))
    #expect(!RiskyRequest.matches("Öffne einen neuen Tab in Obsidian"))
    #expect(!RiskyRequest.matches("Neuer Ordner Reflex-Test in Downloads"))
  }

  @Test func plannerSettingsDecodeFromOlderFiles() throws {
    let old = Data(#"{"offeredModels":{"reasoning":["anthropic:claude-sonnet-5-5"]}}"#.utf8)
    let s = try JSONDecoder().decode(ReflexSettings.self, from: old)
    #expect(s.planner == ReflexSettings.defaultPlanner)
    #expect(s.offeredModels["planner"] == ReflexSettings.defaultOfferedModels["planner"])
    #expect(s.planCache)
    let off = try JSONDecoder().decode(ReflexSettings.self, from: Data(#"{"planner":null}"#.utf8))
    #expect(off.planner == nil)
  }
}

/// Waits until cancelled, then fails the way URLSession does.
struct CancelledPlanner: ReasoningModel {
  let descriptor = ModelDescriptor(role: .reasoning, provider: "fake", modelId: "fast")
  func plan(request: String, context: ReasoningContext) async throws -> Plan {
    while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
    throw URLError(.cancelled)
  }
  func repair(_ request: RepairRequest) async throws -> PlanPatch { throw URLError(.cancelled) }
}

import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// A reasoning model whose writes record whether an app action was dispatched while they were
/// still running. Replies come in order; `failing` makes every write throw.
actor WritingFake: ReasoningModel {
  nonisolated let descriptor = ModelDescriptor(role: .reasoning, provider: "fake", modelId: "fake-writer")
  private let actuator: FakeActuator
  private var replies: [String]
  private let failing: Bool
  private(set) var requests: [GenerationRequest] = []
  /// Per write, in order: an action was dispatched while this write was running.
  private(set) var overlaps: [Bool] = []

  init(actuator: FakeActuator, replies: [String], failing: Bool) {
    self.actuator = actuator
    self.replies = replies
    self.failing = failing
  }

  func plan(request: String, context: ReasoningContext) async throws -> Plan {
    throw ProviderTestError.noPlan
  }

  func repair(_ request: RepairRequest) async throws -> PlanPatch {
    PlanPatch(decision: .abort, reason: "no repairs in these tests")
  }

  func generate(_ request: GenerationRequest) async throws -> String {
    requests.append(request)
    var seen = false
    for _ in 0..<100 {
      if await actuator.commands.count > 0 {
        seen = true
        break
      }
      try await Task.sleep(for: .milliseconds(5))
    }
    overlaps.append(seen)
    if failing { throw ProviderTestError.noPlan }
    return replies.isEmpty ? "" : replies.removeFirst()
  }
}

/// An orchestrator with fakes only: nothing touches a real app or model.
struct WritingRig {
  let actuator: FakeActuator
  let writer: WritingFake
  let presenter: RecordingPresenter
  let orchestrator: Orchestrator

  init(replies: [String], failing: Bool = false) {
    let actuator = FakeActuator()
    let writer = WritingFake(actuator: actuator, replies: replies, failing: failing)
    let presenter = RecordingPresenter()
    self.actuator = actuator
    self.writer = writer
    self.presenter = presenter
    orchestrator = Orchestrator(
      dependencies: Orchestrator.Dependencies(
        perceiver: FakePerceiver(), candidates: SimpleCandidates(), actuator: actuator,
        decision: ScriptedDecision(), reasoning: writer, presenter: presenter, ownPid: 1),
      settings: ReflexSettings(), sleep: { _ in })
  }
}

/// Parallel writing: a write may run beside an independent next step, and a rewrite may run during
/// the app launch before it. The text is awaited before it is used; nothing starts on a guess.
@Suite struct ParallelWritingTests {
  static let summarize = Step(id: "g1", intent: "Artikel zusammenfassen",
    action: Action(kind: .generate, text: "Fasse zusammen", value: "summary"), postcondition: "-")
  static let openNotes = Step(id: "a1", intent: "Notizen öffnen",
    action: Action(kind: .openApp, bundleId: "com.apple.Notes", appName: "Notizen"), postcondition: "Notizen ist offen.")
  static let show = Step(id: "s1", intent: "Zeigen", action: Action(kind: .show, text: "{{summary}}"), postcondition: "-")

  @Test func writeRunsBesideTheNamedLaunchAndIsAwaitedBeforeUse() async throws {
    let rig = WritingRig(replies: ["Kurz: Strom."])
    let plan = Plan(goal: "g", steps: [Self.summarize, Self.openNotes, Self.show])
    let result = await rig.orchestrator.run(plan: plan, request: "Fasse die Story zusammen und öffne Notizen")
    #expect(result.outcome == .succeeded)
    #expect(await rig.writer.overlaps == [true])
    #expect(await rig.actuator.commands.map(\.action.kind) == [.openApp])
    #expect(await rig.presenter.answers == ["Kurz: Strom."])
    // The source is the window as it was before the launch ran.
    let request = try #require(await rig.writer.requests.first)
    #expect(request.content.contains("iCloud"))
    #expect(request.screenshot == nil)
  }

  @Test func originalProseNeedsOnlyTheRequest() async throws {
    let rig = WritingRig(replies: ["Happy birthday!"])
    var write = Self.summarize
    write.action.text = "[REQUEST_ONLY] Write a birthday greeting"
    let request = "Open Notes and write a birthday greeting"
    let result = await rig.orchestrator.run(plan: Plan(goal: "Greeting", steps: [Self.openNotes, write, Self.show]), request: request)
    #expect(result.stats.succeeded)
    let calls = await rig.writer.requests
    #expect(calls.count == 1)
    let call = try #require(calls.first)
    #expect(call.userRequest == request && call.content.isEmpty && call.app == nil && call.screenshot == nil)
    #expect(call.instruction == "Write a birthday greeting")
    #expect(Orchestrator.requestOnlyInstruction(write, request: "Fasse den Artikel zusammen") == nil)
  }

  @Test func rewriteStartsDuringTheLaunchBeforeIt() async throws {
    let rig = WritingRig(replies: ["Kurz: Strom.", "Gern, danke."])
    let rewrite = Step(id: "g2", intent: "Antwort formulieren",
      action: Action(kind: .generate, text: "Formuliere {{summary}}", value: "reply"), postcondition: "-")
    let show = Step(id: "s2", intent: "Zeigen", action: Action(kind: .show, text: "{{reply}}"), postcondition: "-")
    // The request does not name the launch, so the summary does not overlap it; the rewrite may.
    let plan = Plan(goal: "g", steps: [Self.summarize, Self.openNotes, rewrite, show])
    let result = await rig.orchestrator.run(plan: plan, request: "Fasse den Artikel zusammen und formuliere dann eine Antwort")
    #expect(result.outcome == .succeeded)
    #expect(await rig.writer.overlaps == [false, true])
    let early = try #require(await rig.writer.requests.last)
    #expect(early.instruction == "Formuliere Kurz: Strom.")
    // A rewrite gets no app, screen, picture or user request, only the instruction.
    #expect(early.userRequest.isEmpty && early.content.isEmpty && early.screenshot == nil && early.app == nil)
    #expect(await rig.presenter.answers == ["Gern, danke."])
  }

  @Test func nothingStartsWhileANameIsStillMissing() async throws {
    let rig = WritingRig(replies: [])
    let rewrite = Step(id: "g2", intent: "Antwort formulieren",
      action: Action(kind: .generate, text: "Formuliere {{missing}}", value: "reply"), postcondition: "-")
    let plan = Plan(goal: "g", steps: [Self.openNotes, rewrite])
    let result = await rig.orchestrator.run(plan: plan, request: "Öffne Notizen und formuliere eine Antwort")
    #expect(result.outcome == .failed("no generated text named missing"))
    #expect(await rig.writer.requests.isEmpty)
  }

  @Test func aLastLaunchIsNotOverlapped() async throws {
    let rig = WritingRig(replies: ["Kurz."])
    let plan = Plan(goal: "g", steps: [Self.summarize, Self.openNotes])
    let result = await rig.orchestrator.run(plan: plan, request: "Fasse zusammen und öffne Notizen")
    #expect(result.outcome == .succeeded)
    #expect(await rig.writer.overlaps == [false])
  }

  @Test func failedWriteEndsTheTaskAndShowsNothing() async throws {
    let rig = WritingRig(replies: [], failing: true)
    let plan = Plan(goal: "g", steps: [Self.summarize, Self.openNotes, Self.show])
    let result = await rig.orchestrator.run(plan: plan, request: "Fasse zusammen und öffne Notizen")
    if case .failed(let why) = result.outcome {
      #expect(why.hasPrefix("Textgenerierung fehlgeschlagen"))
    } else {
      Issue.record("expected a failed task, got \(result.outcome.label)")
    }
    #expect(await rig.presenter.answers.isEmpty)
  }

  @Test func onlyLaunchesAndPressesThatNeedNoWriteOverlap() {
    let request = "Fasse den Artikel zusammen und öffne Notizen"
    #expect(Orchestrator.runsBesideWriting(Self.openNotes, request: request))
    #expect(!Orchestrator.runsBesideWriting(Self.openNotes, request: "Fasse den Artikel zusammen"))

    var conditioned = Self.openNotes
    conditioned.precondition = "Notizen ist schon offen"
    #expect(!Orchestrator.runsBesideWriting(conditioned, request: request))

    var risky = Self.openNotes
    risky.risk = .irreversible
    #expect(!Orchestrator.runsBesideWriting(risky, request: request))

    let press = Step(id: "p1", intent: "Chat auswählen", action: .press,
      target: TargetSpec(description: "Chat „Lion“ in der Liste links"), postcondition: "-")
    #expect(Orchestrator.runsBesideWriting(press, request: request))
    var untargeted = press
    untargeted.target = nil
    #expect(!Orchestrator.runsBesideWriting(untargeted, request: request))

    let typing = Step(id: "t1", intent: "Text eingeben", action: .type("Hallo"), postcondition: "-")
    #expect(!Orchestrator.runsBesideWriting(typing, request: request))
    let filled = Step(id: "p2", intent: "Chat auswählen", action: Action(kind: .press, text: "{{summary}}"),
      target: TargetSpec(description: "Chat"), postcondition: "-")
    #expect(!Orchestrator.runsBesideWriting(filled, request: request))
  }

  @Test func aWriteNeedsReadableTextOrAPicture() {
    let empty = DriverSnapshotResult(snapshotId: "e", target: DriverTarget(pid: 400, windowId: 11),
      windowTitle: "Notizen", elements: [])
    #expect(!Orchestrator.hasSource(nil, screenshot: false))
    #expect(!Orchestrator.hasSource(empty, screenshot: false))
    #expect(Orchestrator.hasSource(empty, screenshot: true))
    #expect(Orchestrator.hasSource(notesSnapshot(), screenshot: false))
  }
}

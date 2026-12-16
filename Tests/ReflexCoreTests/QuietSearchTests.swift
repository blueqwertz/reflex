import AIComputerDriverKit
import Foundation
import Testing
@testable import ReflexCore

struct QuietSearchTests {
  let request = "Öffne Spotify, suche nach Bob Marley und starte noch keine Wiedergabe"

  func frame(empty: Bool = false, hint: Bool = false, results: Bool = false, playing: Bool = false) -> [String: Answer] {
    ["paused": .yesNo(probability: playing ? 0 : 1), "playing": .yesNo(probability: playing ? 1 : 0),
     "query_exact": .yesNo(probability: empty ? 0 : 1), "query_empty": .yesNo(probability: empty ? 1 : 0),
     "results_page": .yesNo(probability: results ? 1 : 0), "search_return": .yesNo(probability: hint ? 1 : 0),
     "box": .box(NormalizedBox(top: 0.02, bottom: 0.07, left: 0.2, right: 0.6), confidence: 0.96)]
  }

  func simulate(_ frames: [[String: Answer]]) async -> (TaskResult, [Action]) {
    let shot = Screenshot(image: ImageAsset(ref: "s", data: Data([1]), format: .jpeg, pixelWidth: 1000, pixelHeight: 800),
      frame: DriverRect(x: 0, y: 0, width: 1000, height: 800))
    let h = Harness(perceiver: FakePerceiver(screenshot: shot), decision: ScriptedDecision(supportsImages: true))
    await h.perceiver.setApp(AppRef(pid: 400, bundleId: SearchPolicy.bundleId))
    await h.decision.set(frames: frames)
    let result = await h.orchestrator.run(request: request)
    return (result, await h.actuator.commands.map(\.action))
  }

  @Test func staleResultsAndDelayedInputNeedOneExplicitSearch() async {
    let (result, actions) = await simulate([frame(empty: true, results: true), frame(empty: true),
      frame(hint: true), frame(hint: true), frame(results: true)])
    #expect(result.stats.succeeded)
    #expect(actions.map(\.kind) == [.openApp, .type, .key])
    #expect(actions.last?.keys == "return")
    #expect(actions.compactMap(\.text) == ["Bob Marley"])
  }

  @Test func suggestionsAloneNeverFinishOrTriggerBlindReturn() async {
    let (result, actions) = await simulate([frame(empty: true), frame()])
    #expect(!result.stats.succeeded)
    #expect(actions.map(\.kind) == [.openApp, .type])
  }

  @Test func playbackChangeStopsBeforeReturn() async {
    let (result, actions) = await simulate([frame(empty: true), frame(hint: true, playing: true)])
    guard case .needsInput = result.outcome else { Issue.record("Expected playback warning"); return }
    #expect(actions.map(\.kind) == [.openApp, .type])
  }

  @Test func visibleNavigationGoalSkipsRemainingPresses() async {
    let h = Harness()
    await h.decision.set(frames: [["step_visible": .yesNo(probability: 1), "goal_visible": .yesNo(probability: 1)]])
    let steps = ["1", "2"].map { Step(id: $0, intent: "Ordner öffnen", action: .press,
      target: TargetSpec(description: "Ordner"), postcondition: "Ordner sichtbar") }
    let result = await h.orchestrator.run(plan: Plan(goal: "Ordner öffnen", steps: steps), request: "Ordner öffnen")
    #expect(result.stats.succeeded)
    #expect(await h.actuator.commands.isEmpty)
  }
}

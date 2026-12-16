import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// Answers only the zoom questions (locate in a crop, positive identity) and hands every other
/// question to the scripted model, so the rest of the orchestrator runs as in the other tests.
actor ZoomingDecision: DecisionModel {
  nonisolated let descriptor = ModelDescriptor(role: .decision, provider: "fake", modelId: "fake-jev")
  nonisolated let capabilities: DecisionCapabilities
  private let base: ScriptedDecision
  private var locations: [Answer]
  private var identities: [Double]
  private(set) var zoomRequests: [DecisionRequest] = []

  init(base: ScriptedDecision, locations: [Answer], identities: [Double]) {
    self.base = base
    self.locations = locations
    self.identities = identities
    capabilities = base.capabilities
  }

  func decide(_ request: DecisionRequest) async throws -> DecisionResult {
    let ids = Set(request.questions.map(\.id))
    guard ids.contains(BoxZoom.questionID) || ids.contains(BoxZoom.identityID) else {
      return try await base.decide(request)
    }
    zoomRequests.append(request)
    var answers: [String: Answer] = [:]
    if ids.contains(BoxZoom.questionID), !locations.isEmpty {
      answers[BoxZoom.questionID] = locations.removeFirst()
    }
    if ids.contains(BoxZoom.identityID) {
      answers[BoxZoom.identityID] = .yesNo(probability: identities.isEmpty ? 0 : identities.removeFirst())
    }
    return DecisionResult(answers: answers, answeredBy: "fake-jev-1", usage: nil, latency: .milliseconds(1))
  }
}

#if canImport(CoreGraphics) && canImport(ImageIO)
/// A real PNG screenshot, 1000 × 800 pixels for a 1000 × 800 point window at (100, 100).
private func screenshotPNG() -> ImageAsset {
  let width = 1000, height = 800
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.setFillColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let encoded = NSMutableData()
  let destination = CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, context.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(destination))
  return ImageAsset(ref: "screenshot-1", data: encoded as Data, format: .png, pixelWidth: width, pixelHeight: height)
}

@Suite struct BoxZoomOrchestratorTests {
  /// The field report: the whole card (x .31–.71, y .18–.26, confidence .57). The control is a
  /// button inside it, found in the zoomed crop.
  private let card = NormalizedBox(top: 0.18, bottom: 0.26, left: 0.31, right: 0.71)
  private let window = DriverRect(x: 100, y: 100, width: 1000, height: 800)

  private func run(
    step: Step = pressNewNote(), locations: [Answer], identities: [Double], cardConfidence: Double = 0.57
  ) async -> (result: TaskResult, commands: [ActionCommand], zoomRequests: [DecisionRequest]) {
    let base = ScriptedDecision(supportsImages: true)
    await base.set(grounding: .choice(choice: "none", confidence: 0.9, probabilities: ["none": 0.9]))
    await base.set(box: .box(card, confidence: cardConfidence))
    let zoom = ZoomingDecision(base: base, locations: locations, identities: identities)
    let perceiver = FakePerceiver(screenshot: Screenshot(image: screenshotPNG(), frame: window))
    let actuator = FakeActuator()
    let orchestrator = Orchestrator(
      dependencies: Orchestrator.Dependencies(
        perceiver: perceiver, candidates: SimpleCandidates(), actuator: actuator, decision: zoom,
        reasoning: nil, difficultReasoning: nil, presenter: RecordingPresenter(), log: nil, ownPid: 1,
        planner: nil, planCache: nil, memory: nil, shell: nil,
        terminalDirectory: { "/Users/test/Downloads" }),
      settings: ReflexSettings(), sleep: { _ in })
    let result = await orchestrator.run(plan: Plan(goal: "g", steps: [step]), request: "r")
    return (result, await actuator.commands, await zoom.zoomRequests)
  }

  private var button: NormalizedBox {
    // Inside the crop: centre (0.5, 0.5), a small control.
    NormalizedBox(top: 0.40, bottom: 0.60, left: 0.40, right: 0.60)
  }

  @Test func zoomedControlIsClickedAtItsWindowPosition() async throws {
    let outcome = await run(locations: [.box(button, confidence: 0.9)], identities: [0.99])
    #expect(outcome.result.outcome == .succeeded)
    let command = try #require(outcome.commands.first)
    guard case .box(let bounds) = command.target else {
      Issue.record("expected the zoomed box as the click target")
      return
    }
    // Crop covers window x .19–.83, y .14–.30; its centre maps to window (.51, .22).
    #expect(abs(bounds.x + bounds.width / 2 - 610) < 1.5)
    #expect(abs(bounds.y + bounds.height / 2 - 276) < 1.5)
    // The test control occupies 20% of a 640 × 128 point crop.
    #expect(abs(bounds.width - 128) < 1)
    #expect(abs(bounds.height - 25.6) < 1)
    // One locate look and one identity look, both on the zoomed crop, never on the whole card.
    #expect(outcome.zoomRequests.count == 2)
    let locate = try #require(outcome.zoomRequests.first)
    #expect(locate.images.map(\.ref) == ["screenshot-1-zoom1"])
    #expect(locate.state.contains("Zoomed image of the window (screenshot-1-zoom1)"))
  }

  @Test func withoutPositiveIdentityNothingIsClicked() async {
    let outcome = await run(locations: [.box(button, confidence: 0.9)], identities: [0.96])
    #expect(outcome.commands.isEmpty)
    #expect(outcome.result.outcome != .succeeded)
  }

  @Test func weakIdentityIsRejected() async {
    let outcome = await run(locations: [.box(button, confidence: 0.9)], identities: [0.23])
    #expect(outcome.commands.isEmpty)
  }

  @Test func lowConfidenceZoomBoxIsNotClicked() async {
    // Below the 0.75 needed for a target that the accessibility tree does not list.
    let outcome = await run(locations: [.box(button, confidence: 0.5)], identities: [0.99])
    #expect(outcome.commands.isEmpty)
    #expect(!outcome.zoomRequests.contains { $0.questions.contains { $0.id == BoxZoom.identityID } })
  }

  @Test func containerAfterEveryLookStaysUnclickedAndLooksAreLimited() async {
    let stillBig = NormalizedBox(top: 0.02, bottom: 0.98, left: 0.02, right: 0.98)
    let outcome = await run(locations: [.box(stillBig, confidence: 0.9), .box(stillBig, confidence: 0.9)],
      identities: [0.99, 0.99])
    #expect(outcome.commands.isEmpty)
    let refs = outcome.zoomRequests.flatMap { $0.images.map(\.ref) }
    #expect(refs.contains("screenshot-1-zoom1"))
    #expect(refs.contains("screenshot-1-zoom2"))
    #expect(!refs.contains("screenshot-1-zoom3"))
    // A container is never confirmed by identity.
    #expect(!outcome.zoomRequests.contains { $0.questions.contains { $0.id == BoxZoom.identityID } })
  }

  @Test func irreversibleStepsNeverZoom() async {
    let outcome = await run(step: pressNewNote(risk: .irreversible),
      locations: [.box(button, confidence: 0.9)], identities: [0.99])
    #expect(outcome.commands.isEmpty)
    #expect(outcome.zoomRequests.isEmpty)
  }
}
#endif

import Foundation
import Testing

@testable import ReflexCore

@Suite struct DecisionReplayTests {
  static let questions = [
    Question(id: "grounding", instructions: "Welches Element?", kind: .choice([ChoiceOption("e1"), ChoiceOption("e2")])),
    Question(id: "post", instructions: "Ist die Notiz offen?", kind: .yesNo()),
    Question(id: "box", instructions: "Wo ist der Knopf? (Bild: shot)", kind: .box(imageRef: "shot")),
  ]

  static func entry(task: String, images: [String] = []) -> DecisionLogEntry {
    DecisionLogEntry(
      taskId: task, kind: .decision, stepId: "s1", phase: "pre", role: .decision, provider: "typesafe",
      modelId: "jev-old", state: "Zustand shot", imageRefs: images, questions: questions,
      answers: [
        "grounding": .choice(choice: "e1", confidence: 0.9, probabilities: ["e1": 0.9, "e2": 0.1]),
        "post": .yesNo(probability: 0.8),
        "box": .box(NormalizedBox(top: 0.1, bottom: 0.3, left: 0.1, right: 0.3), confidence: 0.9),
      ])
  }

  actor Other: DecisionModel {
    nonisolated let descriptor = ModelDescriptor(role: .decision, provider: "typesafe", modelId: "jev-new")
    nonisolated let capabilities = DecisionCapabilities(
      questionKinds: ["choice", "yesNo", "box"], maxChoiceOptions: 255, maxScoreLevels: 10, supportsImages: true,
      imageSideRange: 1...4096)
    private(set) var requests: [DecisionRequest] = []
    func decide(_ request: DecisionRequest) async throws -> DecisionResult {
      requests.append(request)
      return DecisionResult(
        answers: [
          "grounding": .choice(choice: "e2", confidence: 0.6, probabilities: ["e1": 0.4, "e2": 0.6]),
          "post": .yesNo(probability: 0.7),
          "box": .box(NormalizedBox(top: 0.12, bottom: 0.3, left: 0.1, right: 0.32), confidence: 0.8),
        ], answeredBy: "jev-new", usage: nil, latency: .milliseconds(120))
    }
  }

  @Test func casesNeedTheirImages() {
    let png = ImageAsset(ref: "shot", data: Data(), format: .png, pixelWidth: 10, pixelHeight: 10)
    let (cases, skipped) = DecisionReplay.cases(
      from: [Self.entry(task: "a", images: ["shot"]), Self.entry(task: "b", images: ["gone"]),
        DecisionLogEntry(taskId: "c", kind: .task)],
      image: { task, ref in task == "a" && ref == "shot" ? png : nil })
    #expect(cases.count == 1)
    #expect(cases[0].request.images == [png])
    #expect(cases[0].recordedModel == "typesafe:jev-old")
    #expect(skipped.count == 1 && skipped[0].contains("gone"))
  }

  @Test func runComparesPerQuestion() async {
    let (cases, _) = DecisionReplay.cases(from: [Self.entry(task: "a"), Self.entry(task: "b")], image: { _, _ in nil })
    let model = Other()
    let report = await DecisionReplay.run(cases, against: model)
    #expect(report.cases == 2)
    #expect(await model.requests.first?.state == "Zustand shot")
    #expect(report.questions["grounding"]?.agreed == 0)
    #expect(report.questions["post"]?.agreed == 2)
    #expect(abs((report.questions["post"]?.meanDelta ?? 0) - 0.1) < 1e-9)
    #expect(report.questions["box"]?.agreed == 2)
    #expect(report.disagreements.count == 2)
    #expect(report.medianLatencyMs == 120)
    let text = DecisionReplay.format(report, model: "typesafe:jev-new")
    #expect(text.contains("grounding: 0/2 gleich (0 %)"))
    #expect(text.contains("post: 2/2 gleich (100 %)"))
  }

  @Test func comparisons() {
    #expect(DecisionReplay.compare(.yesNo(probability: 0.49), .yesNo(probability: 0.51))?.agree == false)
    let score = Question(id: "q", instructions: "", kind: .score(["a", "b", "c", "d", "e"]))
    let s = DecisionReplay.compare(
      .score(score: 1, confidence: 1, probabilities: [:]), .score(score: 3, confidence: 1, probabilities: [:]), question: score)
    #expect(s == DecisionReplay.Comparison(agree: false, delta: 0.5))
    #expect(DecisionReplay.compare(.yesNo(probability: 1), .choice(choice: "x", confidence: 1, probabilities: [:])) == nil)
    let box = NormalizedBox(top: 0, bottom: 0.5, left: 0, right: 0.5)
    #expect(DecisionReplay.intersectionOverUnion(box, box) == 1)
    #expect(DecisionReplay.intersectionOverUnion(box, NormalizedBox(top: 0.5, bottom: 1, left: 0.5, right: 1)) == 0)
  }

  @Test func imageDimensionsAndLoader() throws {
    // 1x1 PNG header (IHDR 3x2) and a minimal JPEG SOF0 (5x4).
    var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52])
    png.append(contentsOf: [0, 0, 0, 3, 0, 0, 0, 2, 8, 2, 0, 0, 0])
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x04, 0x00, 0x05, 0x03])
    #expect(ImageDimensions.of(png).map { [$0.width, $0.height] } == [3, 2])
    #expect(ImageDimensions.of(jpeg).map { [$0.width, $0.height] } == [5, 4])
    #expect(ImageDimensions.of(Data([1, 2, 3])) == nil)

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reflex-replay-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let images = dir.appendingPathComponent("images")
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    try jpeg.write(to: images.appendingPathComponent(DecisionLog.imageStem(taskId: "t/1", ref: "shot") + ".jpg"))
    let load = DecisionReplay.imageLoader(directory: dir)
    let asset = try #require(load("t/1", "shot"))
    #expect(asset.ref == "shot" && asset.format == .jpeg && asset.pixelWidth == 5)
    #expect(load("t/2", "shot") == nil)
  }
}

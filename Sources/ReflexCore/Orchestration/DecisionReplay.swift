import Foundation

/// Re-asks logged System 1 questions to another `DecisionModel` and compares the answers
/// (EXECUTION-PLAN 6.2, HANDOFF §11 rule 6). Used by `reflex-replay`; pure apart from the model.
public enum DecisionReplay {
  public struct Case: Sendable, Equatable {
    public var taskId: String
    public var stepId: String?
    public var phase: String?
    public var recordedModel: String
    public var request: DecisionRequest
    public var recorded: [String: Answer]
  }

  public struct Comparison: Sendable, Equatable {
    public var agree: Bool
    /// 0 = identical; probability difference, score distance / levels, or 1 − IoU.
    public var delta: Double
  }

  public struct QuestionStats: Sendable, Equatable {
    public var total = 0
    public var agreed = 0
    public var deltaSum = 0.0
    public var agreement: Double { total == 0 ? 0 : Double(agreed) / Double(total) }
    public var meanDelta: Double { total == 0 ? 0 : deltaSum / Double(total) }
  }

  public struct Report: Sendable, Equatable {
    public var cases = 0
    public var failed: [String] = []
    public var skipped: [String] = []
    /// Keyed by question id (`grounding`, `post`, …).
    public var questions: [String: QuestionStats] = [:]
    public var disagreements: [String] = []
    public var latencyMs: [Double] = []

    public var medianLatencyMs: Double? {
      guard !latencyMs.isEmpty else { return nil }
      let sorted = latencyMs.sorted()
      return sorted[sorted.count / 2]
    }
  }

  /// Turns logged decision entries into replayable cases. Entries whose images are not on disk
  /// are skipped (and named), because the question refers to them.
  public static func cases(
    from entries: [DecisionLogEntry], image: (_ taskId: String, _ ref: String) -> ImageAsset?
  ) -> (cases: [Case], skipped: [String]) {
    var cases: [Case] = []
    var skipped: [String] = []
    for entry in entries where entry.kind == .decision {
      let name = "\(entry.taskId)/\(entry.stepId ?? "-")/\(entry.phase ?? "-")"
      guard let state = entry.state, let questions = entry.questions, !questions.isEmpty,
        let answers = entry.answers
      else {
        skipped.append("\(name): no state or questions logged")
        continue
      }
      var images: [ImageAsset] = []
      var missing: [String] = []
      for ref in entry.imageRefs ?? [] {
        if let asset = image(entry.taskId, ref) { images.append(asset) } else { missing.append(ref) }
      }
      guard missing.isEmpty else {
        skipped.append("\(name): image \(missing.joined(separator: ", ")) not saved (enable logImages)")
        continue
      }
      cases.append(
        Case(
          taskId: entry.taskId, stepId: entry.stepId, phase: entry.phase,
          recordedModel: "\(entry.provider ?? "?"):\(entry.modelId ?? "?")",
          request: DecisionRequest(state: state, images: images, questions: questions), recorded: answers))
    }
    return (cases, skipped)
  }

  /// Loads `images/<taskId>-<ref>.{jpg,png}` (or the older `images/<ref>.*`) below `directory`.
  public static func imageLoader(directory: URL) -> @Sendable (String, String) -> ImageAsset? {
    { taskId, ref in
      let dir = directory.appendingPathComponent("images", isDirectory: true)
      for stem in [DecisionLog.imageStem(taskId: taskId, ref: ref), ref] {
        for ext in ["jpg", "png"] {
          let url = dir.appendingPathComponent("\(stem).\(ext)")
          guard let data = try? Data(contentsOf: url), let dims = ImageDimensions.of(data) else { continue }
          return ImageAsset(ref: ref, data: data, format: dims.format, pixelWidth: dims.width, pixelHeight: dims.height)
        }
      }
      return nil
    }
  }

  public static func compare(_ recorded: Answer, _ replayed: Answer, question: Question? = nil) -> Comparison? {
    switch (recorded, replayed) {
    case (.choice(let a, _, _), .choice(let b, _, _)):
      return Comparison(agree: a == b, delta: a == b ? 0 : 1)
    case (.yesNo(let a), .yesNo(let b)):
      return Comparison(agree: (a >= 0.5) == (b >= 0.5), delta: abs(a - b))
    case (.score(let a, _, _), .score(let b, _, _)):
      var levels = 10.0
      if case .score(let names)? = question?.kind, names.count > 1 { levels = Double(names.count - 1) }
      return Comparison(agree: abs(a - b) <= 1, delta: min(abs(a - b) / levels, 1))
    case (.box(let a, _), .box(let b, _)):
      let iou = intersectionOverUnion(a, b)
      return Comparison(agree: iou >= 0.5, delta: 1 - iou)
    default:
      return nil
    }
  }

  public static func intersectionOverUnion(_ a: NormalizedBox, _ b: NormalizedBox) -> Double {
    let w = max(0, min(a.right, b.right) - max(a.left, b.left))
    let h = max(0, min(a.bottom, b.bottom) - max(a.top, b.top))
    let inter = w * h
    let union = (a.right - a.left) * (a.bottom - a.top) + (b.right - b.left) * (b.bottom - b.top) - inter
    return union > 0 ? inter / union : (a == b ? 1 : 0)
  }

  /// Runs every case against `model`, one after another.
  public static func run(
    _ cases: [Case], against model: any DecisionModel, progress: (@Sendable (Int, Int) -> Void)? = nil
  ) async -> Report {
    var report = Report()
    for (i, c) in cases.enumerated() {
      progress?(i + 1, cases.count)
      let name = "\(c.taskId)/\(c.stepId ?? "-")/\(c.phase ?? "-")"
      let result: DecisionResult
      do {
        result = try await model.decide(c.request)
      } catch {
        report.failed.append("\(name): \(error)")
        continue
      }
      report.cases += 1
      let l = result.latency.components
      report.latencyMs.append(Double(l.seconds) * 1000 + Double(l.attoseconds) / 1e15)
      for question in c.request.questions {
        guard let old = c.recorded[question.id], let new = result.answers[question.id],
          let cmp = compare(old, new, question: question)
        else { continue }
        var stats = report.questions[question.id] ?? QuestionStats()
        stats.total += 1
        stats.deltaSum += cmp.delta
        if cmp.agree { stats.agreed += 1 } else {
          report.disagreements.append("\(name) \(question.id): \(describe(old)) → \(describe(new))")
        }
        report.questions[question.id] = stats
      }
    }
    return report
  }

  public static func describe(_ answer: Answer) -> String {
    switch answer {
    case .choice(let c, let conf, _): "\(c) (\(String(format: "%.2f", conf)))"
    case .yesNo(let p): String(format: "p=%.2f", p)
    case .score(let s, _, _): String(format: "%.1f", s)
    case .box(let b, _): String(format: "box %.2f,%.2f–%.2f,%.2f", b.left, b.top, b.right, b.bottom)
    }
  }

  public static func format(_ report: Report, model: String) -> String {
    var lines = ["Replay gegen \(model): \(report.cases) Fälle, \(report.failed.count) Fehler, \(report.skipped.count) übersprungen"]
    if let median = report.medianLatencyMs { lines.append(String(format: "Latenz Median: %.0f ms", median)) }
    for (id, s) in report.questions.sorted(by: { $0.key < $1.key }) {
      lines.append(
        "  \(id): \(s.agreed)/\(s.total) gleich (\(Int((s.agreement * 100).rounded())) %), mittlere Abweichung "
          + String(format: "%.2f", s.meanDelta))
    }
    if !report.disagreements.isEmpty {
      lines.append("Abweichungen:")
      lines += report.disagreements.prefix(50).map { "  " + $0 }
    }
    if !report.failed.isEmpty {
      lines.append("Fehler:")
      lines += report.failed.prefix(20).map { "  " + $0 }
    }
    if !report.skipped.isEmpty {
      lines.append("Übersprungen:")
      lines += report.skipped.prefix(20).map { "  " + $0 }
    }
    return lines.joined(separator: "\n")
  }
}

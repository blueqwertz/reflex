import Foundation

/// An image sent alongside a decision or reasoning request. `ref` is how text refers to it.
public struct ImageAsset: Sendable, Equatable {
  public enum Format: String, Codable, Sendable { case png, jpeg }

  public var ref: String
  public var data: Data
  public var format: Format
  public var pixelWidth: Int
  public var pixelHeight: Int

  public init(ref: String, data: Data, format: Format, pixelWidth: Int, pixelHeight: Int) {
    self.ref = ref
    self.data = data
    self.format = format
    self.pixelWidth = pixelWidth
    self.pixelHeight = pixelHeight
  }

  public var mediaType: String { format == .png ? "image/png" : "image/jpeg" }
}

/// One option of a choice question. Options keep their order.
public struct ChoiceOption: Codable, Sendable, Equatable {
  public var label: String
  public var description: String?

  public init(_ label: String, _ description: String? = nil) {
    self.label = label
    self.description = description
  }
}

/// Our own question types (HANDOFF §11): what Reflex needs to know, not what one provider offers.
public enum QuestionKind: Sendable, Equatable {
  /// Pick one of the options.
  case choice([ChoiceOption])
  /// Rate on an ordered rubric; level 0 is the first entry.
  case score([String])
  /// Probability that a statement is true. Optional descriptions of the true/false cases.
  case yesNo(whenTrue: String? = nil, whenFalse: String? = nil)
  /// Locate something in the image `imageRef`.
  case box(imageRef: String)

  public var name: String {
    switch self {
    case .choice: "choice"
    case .score: "score"
    case .yesNo: "yesNo"
    case .box: "box"
    }
  }
}

public struct Question: Sendable, Equatable {
  /// Our id for the question; answers come back under it.
  public var id: String
  public var instructions: String
  public var kind: QuestionKind

  public init(id: String, instructions: String, kind: QuestionKind) {
    self.id = id
    self.instructions = instructions
    self.kind = kind
  }
}

public struct DecisionRequest: Sendable, Equatable {
  /// The state all questions are judged against. Images are referenced by their `ref`.
  public var state: String
  public var images: [ImageAsset]
  public var questions: [Question]

  public init(state: String, images: [ImageAsset] = [], questions: [Question]) {
    self.state = state
    self.images = images
    self.questions = questions
  }
}

/// A box in normalized image coordinates: 0...1, origin top-left, y grows downward.
public struct NormalizedBox: Codable, Sendable, Equatable {
  public var top: Double
  public var bottom: Double
  public var left: Double
  public var right: Double

  public init(top: Double, bottom: Double, left: Double, right: Double) {
    self.top = top
    self.bottom = bottom
    self.left = left
    self.right = right
  }

  public var centerX: Double { (left + right) / 2 }
  public var centerY: Double { (top + bottom) / 2 }
  public var isValid: Bool {
    [top, bottom, left, right].allSatisfy { $0.isFinite && (0...1).contains($0) } && top <= bottom
      && left <= right
  }
}

public enum Answer: Sendable, Equatable {
  case choice(choice: String, confidence: Double, probabilities: [String: Double])
  case score(score: Double, confidence: Double, probabilities: [Int: Double])
  case yesNo(probability: Double)
  case box(NormalizedBox, confidence: Double?)

  public var yesProbability: Double? {
    if case .yesNo(let p) = self { return p }
    return nil
  }

  /// Top-1 minus top-2 probability of a choice answer.
  public var choiceMargin: Double? {
    guard case .choice(_, _, let probabilities) = self else { return nil }
    let sorted = probabilities.values.sorted(by: >)
    guard let first = sorted.first else { return nil }
    return first - (sorted.dropFirst().first ?? 0)
  }
}

public struct DecisionUsage: Codable, Sendable, Equatable {
  public var inputTokens: Int
  public var outputTokens: Int

  public init(inputTokens: Int, outputTokens: Int) {
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
  }
}

public struct DecisionResult: Sendable, Equatable {
  public var answers: [String: Answer]
  /// The model id that actually answered (may be a versioned id for an alias).
  public var answeredBy: String
  public var usage: DecisionUsage?
  public var latency: Duration

  public init(answers: [String: Answer], answeredBy: String, usage: DecisionUsage?, latency: Duration) {
    self.answers = answers
    self.answeredBy = answeredBy
    self.usage = usage
    self.latency = latency
  }

  public subscript(_ id: String) -> Answer? { answers[id] }
}

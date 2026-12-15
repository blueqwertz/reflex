import Foundation
import ReflexCore

// Wire format of `POST /v1/systemone` (TypeSafe, checked against openapi.json on 15.12.2026,
// see docs/HANDOFF.md §5). Questions and answers are keyed by our question ids.

struct JevWireRequest: Encodable {
  var model: String
  var state: String
  var questions: [String: JevWireQuestion]
  var assets: [String: JevWireAsset]?
}

struct JevWireAsset: Encodable, Equatable {
  var type = "image"
  var format: String
  var dataBase64: String?
  var part: String?

  enum CodingKeys: String, CodingKey {
    case type, format, part
    case dataBase64 = "data_base64"
  }
}

enum JevWireQuestion: Encodable {
  case noul(instructions: String, whenTrue: String?, whenFalse: String?)
  case choice(instructions: String, criteria: [(String, String?)])
  case score(instructions: String, criteria: [String])
  case box(instructions: String)

  private enum CodingKeys: String, CodingKey { case type, instructions, criteria }
  private struct NoulCriteria: Encodable {
    var whenTrue: String?
    var whenFalse: String?
    enum CodingKeys: String, CodingKey {
      case whenTrue = "true"
      case whenFalse = "false"
    }
  }
  private struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .noul(let instructions, let t, let f):
      try c.encode("noul", forKey: .type)
      try c.encode(instructions, forKey: .instructions)
      if t != nil || f != nil { try c.encode(NoulCriteria(whenTrue: t, whenFalse: f), forKey: .criteria) }
    case .choice(let instructions, let criteria):
      try c.encode("choice", forKey: .type)
      try c.encode(instructions, forKey: .instructions)
      var nested = c.nestedContainer(keyedBy: DynamicKey.self, forKey: .criteria)
      for (label, description) in criteria {
        if let description {
          try nested.encode(description, forKey: DynamicKey(label))
        } else {
          try nested.encodeNil(forKey: DynamicKey(label))
        }
      }
    case .score(let instructions, let criteria):
      try c.encode("score", forKey: .type)
      try c.encode(instructions, forKey: .instructions)
      try c.encode(criteria, forKey: .criteria)
    case .box(let instructions):
      try c.encode("box", forKey: .type)
      try c.encode(instructions, forKey: .instructions)
    }
  }
}

struct JevWireResponse: Decodable {
  var model: String
  var answers: [String: JevWireAnswer]
  var usage: Usage?

  struct Usage: Decodable {
    var inputTokens: Int
    var outputTokens: Int
    enum CodingKeys: String, CodingKey {
      case inputTokens = "input_tokens"
      case outputTokens = "output_tokens"
    }
  }
}

struct JevWireAnswer: Decodable {
  var answer: Answer

  private enum CodingKeys: String, CodingKey { case type, noul, choice, confidence, probabilities, score, box }
  private struct Box: Decodable { var top, bottom, left, right: Double }

  init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .type) {
    case "noul":
      answer = .yesNo(probability: try c.decode(Double.self, forKey: .noul))
    case "choice":
      answer = .choice(
        choice: try c.decode(String.self, forKey: .choice),
        confidence: try c.decode(Double.self, forKey: .confidence),
        probabilities: try c.decodeIfPresent([String: Double].self, forKey: .probabilities) ?? [:])
    case "score":
      let raw = try c.decodeIfPresent([String: Double].self, forKey: .probabilities) ?? [:]
      var probabilities: [Int: Double] = [:]
      for (key, value) in raw { if let level = Int(key) { probabilities[level] = value } }
      answer = .score(
        score: try c.decode(Double.self, forKey: .score),
        confidence: try c.decode(Double.self, forKey: .confidence),
        probabilities: probabilities)
    case "box":
      let b = try c.decode(Box.self, forKey: .box)
      answer = .box(
        NormalizedBox(top: b.top, bottom: b.bottom, left: b.left, right: b.right),
        confidence: try c.decodeIfPresent(Double.self, forKey: .confidence))
    case let other:
      throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown answer type \(other)")
    }
  }
}

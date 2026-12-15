import Foundation

// Codable forms of questions and answers, used by the decision log and the replay tool.
// Shape: {"id": "...", "instructions": "...", "type": "choice", "options": [...]}.

extension Question: Codable {
  private enum CodingKeys: String, CodingKey {
    case id, instructions, type, options, levels, whenTrue, whenFalse, imageRef
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    instructions = try c.decode(String.self, forKey: .instructions)
    switch try c.decode(String.self, forKey: .type) {
    case "choice": kind = .choice(try c.decode([ChoiceOption].self, forKey: .options))
    case "score": kind = .score(try c.decode([String].self, forKey: .levels))
    case "yesNo":
      kind = .yesNo(
        whenTrue: try c.decodeIfPresent(String.self, forKey: .whenTrue),
        whenFalse: try c.decodeIfPresent(String.self, forKey: .whenFalse))
    case "box": kind = .box(imageRef: try c.decode(String.self, forKey: .imageRef))
    case let other:
      throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown question type \(other)")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(instructions, forKey: .instructions)
    try c.encode(kind.name, forKey: .type)
    switch kind {
    case .choice(let options): try c.encode(options, forKey: .options)
    case .score(let levels): try c.encode(levels, forKey: .levels)
    case .yesNo(let t, let f):
      try c.encodeIfPresent(t, forKey: .whenTrue)
      try c.encodeIfPresent(f, forKey: .whenFalse)
    case .box(let ref): try c.encode(ref, forKey: .imageRef)
    }
  }
}

extension Answer: Codable {
  private enum CodingKeys: String, CodingKey {
    case type, choice, confidence, probabilities, score, probability, box
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .type) {
    case "choice":
      self = .choice(
        choice: try c.decode(String.self, forKey: .choice),
        confidence: try c.decode(Double.self, forKey: .confidence),
        probabilities: try c.decode([String: Double].self, forKey: .probabilities))
    case "score":
      let raw = try c.decode([String: Double].self, forKey: .probabilities)
      self = .score(
        score: try c.decode(Double.self, forKey: .score),
        confidence: try c.decode(Double.self, forKey: .confidence),
        probabilities: Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in Int(k).map { ($0, v) } }))
    case "yesNo":
      self = .yesNo(probability: try c.decode(Double.self, forKey: .probability))
    case "box":
      self = .box(
        try c.decode(NormalizedBox.self, forKey: .box),
        confidence: try c.decodeIfPresent(Double.self, forKey: .confidence))
    case let other:
      throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown answer type \(other)")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .choice(let choice, let confidence, let probabilities):
      try c.encode("choice", forKey: .type)
      try c.encode(choice, forKey: .choice)
      try c.encode(confidence, forKey: .confidence)
      try c.encode(probabilities, forKey: .probabilities)
    case .score(let score, let confidence, let probabilities):
      try c.encode("score", forKey: .type)
      try c.encode(score, forKey: .score)
      try c.encode(confidence, forKey: .confidence)
      try c.encode(
        Dictionary(uniqueKeysWithValues: probabilities.map { (String($0.key), $0.value) }),
        forKey: .probabilities)
    case .yesNo(let p):
      try c.encode("yesNo", forKey: .type)
      try c.encode(p, forKey: .probability)
    case .box(let box, let confidence):
      try c.encode("box", forKey: .type)
      try c.encode(box, forKey: .box)
      try c.encodeIfPresent(confidence, forKey: .confidence)
    }
  }
}

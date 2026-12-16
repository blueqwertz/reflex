import Foundation

/// Generic semantic query extraction: which contiguous span of the user's request names the thing
/// an action works on (a search term, a title, a name, a file). Jev only answers choice, score,
/// yesNo and box questions, so the span is picked as a choice.
///
/// No text is generated. Every option is a bounded, contiguous run of words that occurs verbatim in
/// the request, identified by an id (`s0`, `s1`, …). Jev answers with an id; the caller gets back
/// the exact span text for that id, or nil. Only a high-confidence, unambiguous pick counts.
/// Works for any language: spans are word runs, so no word lists are involved.
public enum SemanticQuery {
  /// Our question id; the answer comes back under it.
  public static let questionID = "semantic_query"
  /// Choice label for "no span names the query". Span ids never collide with it.
  public static let noneLabel = "none"
  /// Longest span offered, in words.
  public static let defaultMaxWords = 4
  /// Most spans offered (the choice also carries `none`, so the provider cap is kept).
  public static let defaultMaxSpans = 40
  /// Characters a span never crosses: clause boundaries.
  static let separators: Set<Character> = [",", ";", ".", "!", "?", ":", "\n"]

  /// One option: `text` is a verbatim substring of the request at `range`.
  public struct QuerySpan: Sendable, Equatable {
    public let id: String
    public let text: String
    public let range: Range<String.Index>
    public let wordCount: Int
  }

  /// Confidence and margin a pick needs. Defaults match the grounding thresholds of `ModelSettings`.
  public struct Thresholds: Sendable, Equatable {
    public var minimumConfidence: Double
    public var minimumMargin: Double

    public init(minimumConfidence: Double = 0.85, minimumMargin: Double = 0.30) {
      self.minimumConfidence = minimumConfidence
      self.minimumMargin = minimumMargin
    }
  }

  /// Contiguous word spans of `request`, shortest first, in request order, deduplicated by text.
  /// Bounded by `maxWords` words per span and `maxSpans` spans in total. `excluding`: phrases a span
  /// may not contain (diacritic- and case-insensitively), such as the app a request opens first:
  /// that name is where the request starts, never what it searches for.
  public static func spans(
    in request: String, maxWords: Int = defaultMaxWords, maxSpans: Int = defaultMaxSpans,
    excluding: [String] = []
  ) -> [QuerySpan] {
    let wordLimit = max(1, maxWords)
    let banned = excluding.map { HandRouting.folded($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
      .filter { !$0.isEmpty }
    var words: [Range<String.Index>] = []
    request.enumerateSubstrings(in: request.startIndex..<request.endIndex, options: .byWords) { _, range, _, _ in
      words.append(range)
    }
    var seen: Set<String> = []
    var candidates: [(text: String, range: Range<String.Index>, count: Int)] = []
    for length in 1...wordLimit {
      guard length <= words.count else { break }
      for start in 0...(words.count - length) {
        let first = words[start].lowerBound
        let last = words[start + length - 1].upperBound
        let crossesClause = (start..<(start + length - 1)).contains { index in
          request[words[index].upperBound..<words[index + 1].lowerBound].contains { separators.contains($0) }
        }
        guard !crossesClause else { continue }
        let text = String(request[first..<last])
        let folded = HandRouting.folded(text)
        guard !banned.contains(where: { folded.contains($0) }) else { continue }
        guard seen.insert(text).inserted else { continue }
        candidates.append((text, first..<last, length))
      }
    }
    return candidates.prefix(max(0, maxSpans)).enumerated().map { index, candidate in
      QuerySpan(id: "s\(index)", text: candidate.text, range: candidate.range, wordCount: candidate.count)
    }
  }

  /// The choice question over `spans`, with `none` last. Nil when there is nothing to choose from.
  public static func question(for spans: [QuerySpan]) -> Question? {
    guard !spans.isEmpty else { return nil }
    var options = spans.map { ChoiceOption($0.id, "\"\($0.text)\"") }
    options.append(ChoiceOption(noneLabel, "No span of the request names it."))
    return Question(
      id: questionID,
      instructions: "The user request is the only evidence. Pick the span that names what the request wants "
        + "searched, played, opened or otherwise acted on (a search term, a title, a name, a file), in any "
        + "language. Pick none when no span clearly does. Answer with the option id only; do not write text.",
      kind: .choice(options))
  }

  /// The exact span text for a confident, unambiguous pick; nil for `none`, an unknown id, a non-choice
  /// answer, low confidence, or a close second choice.
  public static func decode(_ answer: Answer?, spans: [QuerySpan], thresholds: Thresholds = Thresholds()) -> String? {
    guard case .choice(let choice, let confidence, let probabilities)? = answer,
          choice != noneLabel, confidence >= thresholds.minimumConfidence,
          let span = spans.first(where: { $0.id == choice }) else { return nil }
    if !probabilities.isEmpty {
      let ranked = probabilities.sorted { $0.value > $1.value }
      guard ranked[0].key == choice else { return nil }
      let second = ranked.count > 1 ? ranked[1].value : 0
      guard ranked[0].value - second >= thresholds.minimumMargin else { return nil }
    }
    return span.text
  }

  /// One Jev call: offers the spans of `request`, returns the decoded span text or nil.
  /// Throws only what the model throws. Nil without a call when the model cannot answer choices.
  public static func extract(
    from request: String, using model: any DecisionModel, thresholds: Thresholds = Thresholds(),
    maxWords: Int = defaultMaxWords, maxSpans: Int = defaultMaxSpans
  ) async throws -> String? {
    let capabilities = model.capabilities
    guard capabilities.supports(.choice([])), capabilities.maxChoiceOptions >= 2 else { return nil }
    let limit = min(maxSpans, capabilities.maxChoiceOptions - 1)
    let spans = spans(in: request, maxWords: maxWords, maxSpans: limit)
    guard let question = question(for: spans) else { return nil }
    let result = try await model.decide(DecisionRequest(
      state: "User request: \(request)", questions: [question]))
    return decode(result[questionID], spans: spans, thresholds: thresholds)
  }
}

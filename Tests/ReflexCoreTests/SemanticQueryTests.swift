import Foundation
import Testing
@testable import ReflexCore

/// Answers the semantic query question with a fixed answer; counts calls.
private final class FixedDecision: DecisionModel, @unchecked Sendable {
  let descriptor = ModelDescriptor(role: .decision, provider: "fake", modelId: "fake-jev")
  let capabilities: DecisionCapabilities
  let answer: Answer?
  private(set) var calls = 0

  init(answer: Answer?, kinds: Set<String> = ["choice", "score", "yesNo", "box"]) {
    self.answer = answer
    capabilities = DecisionCapabilities(
      questionKinds: kinds, maxChoiceOptions: 255, maxScoreLevels: 10, supportsImages: false,
      imageSideRange: 280...1568)
  }

  func decide(_ request: DecisionRequest) async throws -> DecisionResult {
    calls += 1
    var answers: [String: Answer] = [:]
    if let answer { answers[SemanticQuery.questionID] = answer }
    return DecisionResult(answers: answers, answeredBy: "fake-jev", usage: nil, latency: .zero)
  }
}

struct SemanticQueryTests {
  static let request = "Spotify öffnen und bob marley abspielen"

  @Test func offersBobMarleyAsVerbatimBoundedSpan() throws {
    let spans = SemanticQuery.spans(in: Self.request)
    let bob = try #require(spans.first { $0.text == "bob marley" })
    #expect(String(Self.request[bob.range]) == "bob marley")
    #expect(bob.wordCount == 2)
    #expect(spans.allSatisfy { Self.request.contains($0.text) })
    #expect(spans.allSatisfy { $0.wordCount <= SemanticQuery.defaultMaxWords })
    #expect(spans.count <= SemanticQuery.defaultMaxSpans)
    #expect(Set(spans.map(\.id)).count == spans.count)
    #expect(spans.first?.text == "Spotify")
  }

  @Test func spansAreBoundedByWordsAndCount() {
    let long = "one two three four five six seven eight nine ten eleven twelve"
    let spans = SemanticQuery.spans(in: long, maxWords: 3, maxSpans: 7)
    #expect(spans.count == 7)
    #expect(spans.allSatisfy { $0.wordCount <= 3 && long.contains($0.text) })
  }

  @Test func spansDoNotCrossClauseBoundaries() {
    let spans = SemanticQuery.spans(in: "Öffne Notizen, bob marley. Dann schließen!")
    #expect(spans.allSatisfy { !$0.text.contains(",") && !$0.text.contains(".") && !$0.text.contains("!") })
    #expect(!spans.contains { $0.text == "Notizen, bob" })
    #expect(spans.contains { $0.text == "bob marley" })
  }

  @Test func germanAndEnglishRequestsOfferTheirQuery() {
    #expect(SemanticQuery.spans(in: "Play Bob Marley on Spotify").contains { $0.text == "Bob Marley" })
    #expect(SemanticQuery.spans(in: "Open Notes and search for Blue Moon").contains { $0.text == "Blue Moon" })
    #expect(SemanticQuery.spans(in: "Öffne Rechner und suche nach Mülleimer").contains { $0.text == "Mülleimer" })
  }

  @Test func questionIsChoiceWithIdsDescriptionsAndNoneLast() throws {
    let spans = SemanticQuery.spans(in: Self.request)
    let question = try #require(SemanticQuery.question(for: spans))
    #expect(question.id == SemanticQuery.questionID)
    guard case .choice(let options) = question.kind else {
      Issue.record("Expected a choice question")
      return
    }
    #expect(options.count == spans.count + 1)
    #expect(options.last?.label == SemanticQuery.noneLabel)
    let bob = try #require(spans.first { $0.text == "bob marley" })
    #expect(options.contains { $0.label == bob.id && $0.description == "\"bob marley\"" })
    #expect(SemanticQuery.question(for: []) == nil)
  }

  @Test func confidentPickDecodesToTheExactSpan() throws {
    let bob = try #require(SemanticQuery.spans(in: Self.request).first { $0.text == "bob marley" })
    let answer = Answer.choice(choice: bob.id, confidence: 0.95, probabilities: [bob.id: 0.95, "s0": 0.03, "none": 0.02])
    let spans = SemanticQuery.spans(in: Self.request)
    #expect(SemanticQuery.decode(answer, spans: spans) == "bob marley")
  }

  @Test func rejectsNoneUnknownIdsAndNonChoiceAnswers() {
    let spans = SemanticQuery.spans(in: Self.request)
    #expect(SemanticQuery.decode(.choice(choice: "none", confidence: 0.99, probabilities: ["none": 0.99]), spans: spans) == nil)
    #expect(SemanticQuery.decode(.choice(choice: "s999", confidence: 0.99, probabilities: ["s999": 0.99]), spans: spans) == nil)
    #expect(SemanticQuery.decode(.choice(choice: "bob marley", confidence: 0.99, probabilities: [:]), spans: spans) == nil)
    #expect(SemanticQuery.decode(.yesNo(probability: 0.99), spans: spans) == nil)
    #expect(SemanticQuery.decode(nil, spans: spans) == nil)
  }

  @Test func rejectsLowConfidenceAndAmbiguousPicks() throws {
    let bob = try #require(SemanticQuery.spans(in: Self.request).first { $0.text == "bob marley" })
    let spans = SemanticQuery.spans(in: Self.request)
    let low = Answer.choice(choice: bob.id, confidence: 0.6, probabilities: [bob.id: 0.6, "s0": 0.4])
    #expect(SemanticQuery.decode(low, spans: spans) == nil)
    let close = Answer.choice(choice: bob.id, confidence: 0.95, probabilities: [bob.id: 0.5, "s0": 0.45])
    #expect(SemanticQuery.decode(close, spans: spans) == nil)
    let otherTop = Answer.choice(choice: bob.id, confidence: 0.95, probabilities: ["s0": 0.9, bob.id: 0.05])
    #expect(SemanticQuery.decode(otherTop, spans: spans) == nil)
  }

  @Test func extractReturnsOnlyTheSpanJevPicks() async throws {
    let bob = try #require(SemanticQuery.spans(in: Self.request).first { $0.text == "bob marley" })
    let model = FixedDecision(answer: .choice(choice: bob.id, confidence: 0.97, probabilities: [bob.id: 0.97, "none": 0.03]))
    let text = try await SemanticQuery.extract(from: Self.request, using: model)
    #expect(text == "bob marley")
    #expect(model.calls == 1)
    #expect(text.map { Self.request.contains($0) } == true)
  }

  @Test func extractReturnsNilWhenNoneOrUnsure() async throws {
    let none = FixedDecision(answer: .choice(choice: "none", confidence: 0.99, probabilities: ["none": 0.99]))
    #expect(try await SemanticQuery.extract(from: Self.request, using: none) == nil)
    let unsure = FixedDecision(answer: .choice(choice: "s1", confidence: 0.5, probabilities: ["s1": 0.5]))
    #expect(try await SemanticQuery.extract(from: Self.request, using: unsure) == nil)
    let missing = FixedDecision(answer: nil)
    #expect(try await SemanticQuery.extract(from: Self.request, using: missing) == nil)
  }

  @Test func extractSkipsModelsWithoutChoiceAndEmptyRequests() async throws {
    let noChoice = FixedDecision(answer: .yesNo(probability: 1), kinds: ["yesNo"])
    #expect(try await SemanticQuery.extract(from: Self.request, using: noChoice) == nil)
    #expect(noChoice.calls == 0)
    let empty = FixedDecision(answer: .choice(choice: "s0", confidence: 1, probabilities: ["s0": 1]))
    #expect(try await SemanticQuery.extract(from: " ,. ", using: empty) == nil)
    #expect(empty.calls == 0)
  }
}

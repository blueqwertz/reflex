import Foundation
import Testing

@testable import Minds
@testable import ReflexCore

@Suite struct StreamingAnswererTests {
  @Test func piecesFromBothWireFormats() {
    #expect(StreamingAnswerer.piece(#"{"choices":[{"delta":{"content":"Morgen "}}]}"#, wire: .chatCompletions) == "Morgen ")
    #expect(StreamingAnswerer.piece(#"{"choices":[{"delta":{}}]}"#, wire: .chatCompletions) == nil)
    #expect(
      StreamingAnswerer.piece(
        #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"bewölkt"}}"#, wire: .anthropic)
        == "bewölkt")
    #expect(StreamingAnswerer.piece(#"{"type":"message_start"}"#, wire: .anthropic) == nil)
    #expect(StreamingAnswerer.piece("[DONE]", wire: .chatCompletions) == nil)
  }

  @Test func theQuestionCarriesDateAndPlace() {
    let context = AnswerContext(
      locale: "de", now: Date(timeIntervalSince1970: 1_797_400_000), timeZone: "Europe/Vienna")
    let message = StreamingAnswerer.userMessage("Wie wird das Wetter morgen?", context: context)
    #expect(message.hasPrefix("Wie wird das Wetter morgen?"))
    #expect(message.contains("Europe/Vienna"))
    #expect(message.contains("2026"))
  }
}

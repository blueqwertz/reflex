import Foundation

/// One question and its answer, so a follow-up in the same panel has context.
public struct ChatTurn: Sendable, Equatable {
  public var question: String
  public var answer: String

  public init(question: String, answer: String) {
    self.question = question
    self.answer = answer
  }
}

/// What a direct answer may use besides the question.
public struct AnswerContext: Sendable, Equatable {
  public var locale: String
  public var now: Date
  public var timeZone: String
  public var frontmostApp: String?
  public var history: [ChatTurn]

  public init(
    locale: String = "de", now: Date = Date(), timeZone: String = TimeZone.current.identifier,
    frontmostApp: String? = nil, history: [ChatTurn] = []
  ) {
    self.locale = locale
    self.now = now
    self.timeZone = timeZone
    self.frontmostApp = frontmostApp
    self.history = history
  }
}

/// A language model that answers a question in words, streamed: the stream yields text pieces
/// in order as they arrive.
public protocol AnswerStreaming: Sendable {
  func stream(_ question: String, context: AnswerContext) -> AsyncThrowingStream<String, Error>
}

/// Decides whether a request is a question to answer in words or a task to carry out on the Mac.
/// Clear commands ("öffne …", "schreib …") go to the planner at once; everything else is asked to
/// System 1 (one yes/no question, ~0.3 s).
public enum RequestRouter {
  public enum Route: Sendable, Equatable { case answer, task }

  static let questionID = "answerOnly"

  /// Command verbs at the start of a request: always a task.
  static let commandStarts = [
    "öffne", "öffnen", "schließ", "schreib", "klick", "geh ", "gehe ", "such in", "suche in", "erstell", "leg ",
    "lege ", "lösch", "send", "schick", "start", "mach ", "kopier", "füg", "spiel", "scroll", "tipp", "markier",
    "speicher", "verschieb", "benenn", "antworte", "fasse", "fass ", "zeig mir in", "trag ", "aktivier",
    "deaktivier", "stell ", "setz", "open", "close", "write", "click", "create", "send", "delete", "type", "go to",
    "play", "save", "move", "rename", "reply", "summarize", "copy", "paste",
  ]

  public static func looksLikeCommand(_ request: String) -> Bool {
    var text = request.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    for polite in ["bitte ", "kannst du ", "könntest du ", "please ", "can you "] where text.hasPrefix(polite) {
      text = String(text.dropFirst(polite.count))
    }
    return commandStarts.contains { text.hasPrefix($0) }
  }

  public static func classifierRequest(
    _ request: String, frontmostApp: String?, history: [ChatTurn] = []
  ) -> DecisionRequest {
    var state = "User request to Reflex, an assistant that can operate this Mac or answer in words:\n\(request)"
    if let frontmostApp { state += "\nFrontmost app: \(frontmostApp)" }
    if let last = history.last {
      // A follow-up ("und in Berlin?") continues the conversation it follows.
      state += "\nThis follows a question Reflex just answered in words: \(last.question)"
    }
    return DecisionRequest(
      state: state,
      questions: [
        Question(
          id: questionID,
          instructions:
            "The request only asks for information or a conversation reply that can be given in words from general knowledge or a web search (weather, facts, explanations, advice, calculations, translations of text written in the request). It does not ask to open, click, type, write into, send, change or read anything on this Mac or its screen. Checking the user's appointments or finding a free slot in their schedule requires reading their Calendar.",
          kind: .yesNo())
      ])
  }

  /// `.answer` only when System 1 is very sure (0.9); anything unclear goes to the planner, which
  /// can still answer with a show step.
  public static func route(
    _ request: String, frontmostApp: String?, history: [ChatTurn] = [], decision: any DecisionModel,
    threshold: Double = 0.9
  ) async -> Route {
    if looksLikeCommand(request) { return .task }
    guard
      let result = try? await decision.decide(
        classifierRequest(request, frontmostApp: frontmostApp, history: history)),
      let p = result.answers[questionID]?.yesProbability
    else { return .task }
    return p >= threshold ? .answer : .task
  }
}

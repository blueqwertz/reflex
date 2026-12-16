import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import ReflexCore

/// Direct answers for requests that need no action on the Mac ("Wie wird das Wetter morgen?"),
/// streamed token by token. Two wire formats: OpenAI-compatible `chat/completions` with
/// `stream: true` (OpenRouter adds a web search when `webSearch` is not `false`) and Anthropic
/// Messages with `stream: true`.
///
/// Settings: the role's `ModelSettings` (`modelId`, `endpoint`), `parameters`: `maxTokens`
/// (1500), `timeoutSeconds` (30, idle time between bytes), `reasoningEffort`/`effort`,
/// `webSearch` (`true` by default on OpenRouter), `webResults` (3), OpenRouter routing as for the
/// planner.
public struct StreamingAnswerer: AnswerStreaming {
  public enum Wire: Sendable { case chatCompletions, anthropic }

  private let settings: ModelSettings
  private let apiKey: String
  private let wire: Wire
  private let endpoint: URL

  public init(settings: ModelSettings, apiKey: String?, wire: Wire) throws {
    guard let apiKey, !apiKey.isEmpty else { throw ProviderError.missingAPIKey(settings.provider) }
    guard let raw = settings.endpoint, let endpoint = URL(string: raw) else {
      throw ProviderError.misconfigured("answer endpoint missing")
    }
    self.settings = settings
    self.apiKey = apiKey
    self.wire = wire
    self.endpoint = endpoint
  }

  static let system = """
    You are Reflex, an assistant on the user's Mac. Answer the user's question directly, in \
    their language, as briefly as the question allows: lead with the answer, then only the \
    details that matter. Light markdown is fine (bold, short lists); no headings, no tables.
    - Use the web results you are given for anything current (weather, news, prices, hours) \
    and do not invent such facts; say so if the results do not contain it.
    - If a place matters and the user named none, assume the main city of their time zone and \
    say which place you mean.
    """

  static func userMessage(_ question: String, context: AnswerContext) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: context.locale)
    formatter.timeZone = TimeZone(identifier: context.timeZone)
    formatter.dateFormat = "EEEE, d. MMMM yyyy, HH:mm"
    return "\(question)\n\n(Now: \(formatter.string(from: context.now)), time zone \(context.timeZone), locale \(context.locale))"
  }

  func makeRequest(_ question: String, context: AnswerContext) throws -> URLRequest {
    var messages: [[String: Any]] = []
    for turn in context.history.suffix(6) {
      messages.append(["role": "user", "content": turn.question])
      messages.append(["role": "assistant", "content": turn.answer])
    }
    messages.append(["role": "user", "content": Self.userMessage(question, context: context)])
    let maxTokens = settings.intParameter("maxTokens") ?? 1500
    var body: [String: Any] = ["model": settings.modelId, "stream": true, "max_tokens": maxTokens]
    var request = URLRequest(url: endpoint, timeoutInterval: settings.doubleParameter("timeoutSeconds") ?? 30)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("text/event-stream", forHTTPHeaderField: "accept")
    switch wire {
    case .chatCompletions:
      body["messages"] = [["role": "system", "content": Self.system]] + messages
      let openRouter = settings.provider == "openrouter"
      if let effort = settings.parameter("reasoningEffort"), !effort.isEmpty {
        if openRouter { body["reasoning"] = ["effort": effort] } else { body["reasoning_effort"] = effort }
      }
      if openRouter {
        if settings.parameter("webSearch") != "false" {
          body["plugins"] = [["id": "web", "max_results": settings.intParameter("webResults") ?? 3]]
        }
        if let routing = ChatCompletionsReasoningModel.routing(settings),
          let data = try? JSONEncoder().encode(routing),
          let object = try? JSONSerialization.jsonObject(with: data)
        {
          body["provider"] = object
        }
      }
      request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
    case .anthropic:
      body["system"] = Self.system
      body["messages"] = messages
      if let effort = settings.parameter("effort"), !effort.isEmpty { body["output_config"] = ["effort": effort] }
      request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
      request.setValue(settings.parameter("anthropicVersion") ?? "2026-10-21", forHTTPHeaderField: "anthropic-version")
    }
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  /// The text piece in one server-sent event's data, if any.
  static func piece(_ payload: String, wire: Wire) -> String? {
    guard let data = payload.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    switch wire {
    case .chatCompletions:
      let choices = object["choices"] as? [[String: Any]]
      let delta = choices?.first?["delta"] as? [String: Any]
      return delta?["content"] as? String
    case .anthropic:
      guard object["type"] as? String == "content_block_delta",
        let delta = object["delta"] as? [String: Any], delta["type"] as? String == "text_delta"
      else { return nil }
      return delta["text"] as? String
    }
  }

  public func stream(_ question: String, context: AnswerContext) -> AsyncThrowingStream<String, Error> {
    let wire = self.wire
    let request: URLRequest
    do {
      request = try makeRequest(question, context: context)
    } catch {
      return AsyncThrowingStream { $0.finish(throwing: error) }
    }
    return AsyncThrowingStream { continuation in
      let task = Task {
        #if canImport(Darwin)
          do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
              var body = ""
              for try await line in bytes.lines { body += line; if body.count > 600 { break } }
              throw ProviderError.from(HTTPResponse(status: http.statusCode, headers: [:], body: Data(body.utf8)))
                ?? ProviderError.http(status: http.statusCode, detail: String(body.prefix(300)))
            }
            for try await line in bytes.lines {
              guard line.hasPrefix("data:") else { continue }
              let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
              if payload == "[DONE]" { break }
              if let piece = Self.piece(payload, wire: wire), !piece.isEmpty { continuation.yield(piece) }
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: Task.isCancelled ? CancellationError() : error)
          }
        #else
          continuation.finish(throwing: ProviderError.misconfigured("streaming needs macOS"))
        #endif
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}

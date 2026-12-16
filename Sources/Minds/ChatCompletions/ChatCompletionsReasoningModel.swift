import Foundation
import ReflexCore

/// System 2 on any OpenAI-compatible `chat/completions` endpoint with strict JSON-schema output
/// (Cerebras, Groq, OpenRouter, …) behind `ReasoningModel` (Phase 7: fast planner).
///
/// The answer is a JSON object under `response_format: json_schema` (strict) with the same plan
/// and patch schemas as the Claude tools. Our own validation runs on top; a rejected answer goes
/// back once as a user message.
///
/// Settings (`ModelSettings`): `modelId`, `endpoint` (full URL of `chat/completions`),
/// `parameters`: `apiKey` (which `SecretKey`; default by provider: `OPENROUTER_API_KEY` for
/// `openrouter`, else `CEREBRAS_API_KEY`), `maxTokens` (4096, sent as `max_completion_tokens`),
/// `timeoutSeconds` (20), `retries` (2), `validationRetries` (1), `reasoningEffort` (e.g. `none`,
/// `low`; OpenRouter gets `reasoning.effort`, others `reasoning_effort`), `strict` (`false` makes
/// the schema a hint only), `images` (`off` never sends the screenshot), `schemaInPrompt` (`true`
/// also puts the schema into the system prompt, for providers that ignore `response_format`).
/// OpenRouter routing: `providerOrder` (comma-separated slugs, e.g. `cerebras`), `providerSort`
/// (`throughput`, `latency`, `price`), `allowFallbacks` (`false` pins the listed providers),
/// `requireParameters` (`true`: only providers that support every parameter sent).
/// `responseFormat`: `json_schema` (default), `json_object`, or `none` (schema only in the prompt;
/// for providers such as Cerebras on OpenRouter that do not take `response_format`).
public struct ChatCompletionsReasoningModel: ReasoningModel {
  public let descriptor: ModelDescriptor

  private let endpoint: URL
  private let apiKey: String
  private let transport: any HTTPTransport
  private let maxTokens: Int
  private let timeout: TimeInterval
  private let retries: Int
  private let validationRetries: Int
  private let reasoningEffort: String?
  private let strict: Bool
  private let images: Bool
  private let schemaInPrompt: Bool
  private let openRouter: Bool
  private let routing: JSONValue?
  private let responseFormat: String
  private let sleep: @Sendable (Double) async throws -> Void
  private let log = ReflexLog.logger("chat-completions")

  /// The secret a settings entry names (`parameters.apiKey`), default Cerebras.
  public static func secretKey(for settings: ModelSettings) -> SecretKey {
    settings.parameter("apiKey").flatMap(SecretKey.init(rawValue:))
      ?? ProviderCatalog.info(settings.provider)?.secretKey ?? .openrouter
  }

  public init(
    settings: ModelSettings, apiKey: String?, transport: any HTTPTransport = URLSessionTransport(),
    sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
  ) throws {
    guard let apiKey, !apiKey.isEmpty else {
      throw ProviderError.missingAPIKey(Self.secretKey(for: settings).displayName)
    }
    guard let raw = settings.endpoint, let endpoint = URL(string: raw) else {
      throw ProviderError.misconfigured("planner endpoint missing")
    }
    guard !settings.modelId.isEmpty else { throw ProviderError.misconfigured("planner model id missing") }
    self.endpoint = endpoint
    self.apiKey = apiKey
    self.transport = transport
    self.sleep = sleep
    maxTokens = settings.intParameter("maxTokens") ?? 4096
    timeout = settings.doubleParameter("timeoutSeconds") ?? 20
    retries = settings.intParameter("retries") ?? 2
    validationRetries = settings.intParameter("validationRetries") ?? 1
    reasoningEffort = settings.parameter("reasoningEffort").flatMap { $0.isEmpty ? nil : $0 }
    strict = settings.parameter("strict") != "false"
    images = settings.parameter("images") != "off"
    responseFormat = settings.parameter("responseFormat") ?? "json_schema"
    schemaInPrompt = settings.parameter("schemaInPrompt") == "true" || responseFormat != "json_schema"
    openRouter = settings.provider == "openrouter"
    routing = Self.routing(settings)
    descriptor = ModelDescriptor(role: .reasoning, provider: settings.provider, modelId: settings.modelId)
  }

  public func plan(request: String, context: ReasoningContext) async throws -> Plan {
    let prompt = ClaudePlanSchema.planPrompt(request: request, context: context, closing: "Answer with the plan.")
    return try await complete(
      schemaName: "plan", schema: ClaudePlanSchema.plan, prompt: prompt, screenshot: context.screenshot
    ) { input in
      let plan = try input.decode(Plan.self)
      try plan.validate()
      return plan
    }
  }

  public func repair(_ request: RepairRequest) async throws -> PlanPatch {
    let prompt = ClaudePlanSchema.repairPrompt(
      request, closing: "Answer with the repair. Patch from the current step unless an earlier step must be redone.")
    return try await complete(
      schemaName: "repair", schema: ClaudePlanSchema.patch, prompt: prompt, screenshot: request.context.screenshot
    ) { input in
      let patch = ClaudePlanSchema.normalized(try input.decode(PlanPatch.self))
      try patch.validate(against: request.plan)
      return patch
    }
  }

  /// A bare HEAD to the endpoint: the answer (401/405) does not matter, the TLS connection stays
  /// in URLSession's pool for the plan call.
  public func warmUp() async {
    _ = try? await transport.send(HTTPRequest(url: endpoint, method: "HEAD", timeout: 5))
  }

  // MARK: The request loop

  private func complete<T: Sendable>(
    schemaName: String, schema: JSONValue, prompt: String, screenshot: ImageAsset?,
    system baseSystem: String = ClaudePlanSchema.jsonSystem,
    accept: (JSONValue) throws -> T
  ) async throws -> T {
    var system = baseSystem
    if schemaInPrompt { system += "\n\nJSON schema of the answer:\n" + Self.compactJSON(schema) }
    var messages: [JSONValue] = [
      ["role": "system", "content": .string(system)],
      ["role": "user", "content": Self.userContent(prompt, screenshot: images ? screenshot : nil)],
    ]
    var lastProblem = ""
    for turn in 0...validationRetries {
      let response = try await send(makeHTTPRequest(messages: messages, schemaName: schemaName, schema: schema))
      let reply = try Self.decodeReply(response.body)
      if let u = reply.usage {
        log.notice("\(descriptor.modelId) \(schemaName): in \(u.input) (cached \(u.cacheRead)), out \(u.output)")
      }
      if reply.finishReason == "length" {
        throw ProviderError.badResponse("output cut off at maxTokens (\(maxTokens))")
      }
      if let refusal = reply.refusal { throw ProviderError.refused(refusal) }
      messages.append(["role": "assistant", "content": .string(reply.content)])
      do {
        guard let data = reply.content.data(using: .utf8),
          let value = try? JSONDecoder().decode(JSONValue.self, from: Self.stripFence(data))
        else { throw ProviderError.badResponse("answer is not JSON") }
        return try accept(value)
      } catch {
        lastProblem = ClaudeReasoningModel.describe(error)
        log.notice("turn \(turn): answer rejected: \(lastProblem)")
        messages.append([
          "role": "user", "content": .string("Rejected: \(lastProblem). Answer again with a corrected JSON object."),
        ])
      }
    }
    throw ProviderError.badResponse("\(schemaName) still invalid after \(validationRetries) retry: \(lastProblem)")
  }

  private func send(_ http: HTTPRequest) async throws -> HTTPResponse {
    try await withRetries(retries, sleep: sleep) {
      let response: HTTPResponse
      do {
        response = try await transport.send(http)
      } catch let error as ProviderError {
        throw error
      } catch {
        // Stop pressed: URLSession throws URLError(.cancelled); that is no transport failure
        // to retry or fall back from.
        if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
        throw ProviderError.transport(error.localizedDescription)
      }
      if let error = ProviderError.from(response) { throw error }
      return response
    }
  }

  // MARK: Encoding (internal for tests)

  func makeHTTPRequest(messages: [JSONValue], schemaName: String, schema: JSONValue) throws -> HTTPRequest {
    var body: [String: JSONValue] = [
      "model": .string(descriptor.modelId),
      "messages": .array(messages),
    ]
    // OpenRouter maps `max_tokens` for every provider; some (Cerebras) list no other name.
    body[openRouter ? "max_tokens" : "max_completion_tokens"] = .number(Double(maxTokens))
    switch responseFormat {
    case "none": break
    case "json_object": body["response_format"] = ["type": "json_object"]
    default:
      body["response_format"] = [
        "type": "json_schema",
        "json_schema": ["name": .string(schemaName), "strict": .bool(strict), "schema": schema],
      ]
    }
    if let reasoningEffort {
      if openRouter { body["reasoning"] = ["effort": .string(reasoningEffort)] } else { body["reasoning_effort"] = .string(reasoningEffort) }
    }
    if let routing { body["provider"] = routing }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let headers = [
      "authorization": "Bearer \(apiKey)", "content-type": "application/json", "accept": "application/json",
    ]
    return HTTPRequest(url: endpoint, headers: headers, body: try encoder.encode(JSONValue.object(body)), timeout: timeout)
  }

  static func routing(_ settings: ModelSettings) -> JSONValue? {
    guard settings.provider == "openrouter" else { return nil }
    var p: [String: JSONValue] = [:]
    let order = ClaudeReasoningModel.list(settings.parameter("providerOrder"))
    if !order.isEmpty { p["order"] = .array(order.map { .string($0) }) }
    if let sort = settings.parameter("providerSort"), !sort.isEmpty { p["sort"] = .string(sort) }
    if settings.parameter("allowFallbacks") == "false" { p["allow_fallbacks"] = false }
    if settings.parameter("requireParameters") == "true" { p["require_parameters"] = true }
    return p.isEmpty ? nil : .object(p)
  }

  static func compactJSON(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
  }

  static func userContent(_ text: String, screenshot: ImageAsset?) -> JSONValue {
    guard let image = screenshot else { return .string(text) }
    let url = "data:\(image.mediaType);base64,\(image.data.base64EncodedString())"
    return [
      ["type": "text", "text": .string(text)],
      ["type": "image_url", "image_url": ["url": .string(url)]],
    ]
  }

  // MARK: Decoding (internal for tests)

  struct Reply {
    var content: String
    var finishReason: String?
    var refusal: String?
    var usage: ClaudeReasoningModel.Usage?
  }

  static func decodeReply(_ body: Data) throws -> Reply {
    guard let value = try? JSONDecoder().decode(JSONValue.self, from: body),
      let choice = value["choices"]?.arrayValue?.first, let message = choice["message"]
    else { throw ProviderError.badResponse("not a chat completions response") }
    var usage: ClaudeReasoningModel.Usage?
    if let u = value["usage"], case .object = u {
      // prompt_tokens includes cached ones; Usage counts them apart, as the Messages API does.
      let cached = u["prompt_tokens_details"]?["cached_tokens"]?.intValue ?? 0
      usage = ClaudeReasoningModel.Usage(
        input: (u["prompt_tokens"]?.intValue ?? 0) - cached, cacheRead: cached,
        output: u["completion_tokens"]?.intValue ?? 0)
    }
    return Reply(
      content: message["content"]?.stringValue ?? "", finishReason: choice["finish_reason"]?.stringValue,
      refusal: message["refusal"]?.stringValue, usage: usage)
  }

  /// The usage in a chat completions response body, if any (for meters and benches).
  public static func usage(in body: Data) -> ClaudeReasoningModel.Usage? {
    (try? decodeReply(body))?.usage
  }

  /// Some models wrap JSON in a Markdown fence even under a response schema.
  static func stripFence(_ data: Data) -> Data {
    var text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.hasPrefix("```") else { return data }
    if let firstNewline = text.firstIndex(of: "\n") { text = String(text[text.index(after: firstNewline)...]) }
    if text.hasSuffix("```") { text = String(text.dropLast(3)) }
    return Data(text.utf8)
  }
}

extension ChatCompletionsReasoningModel: TranscriptCleaning {
  public func clean(_ transcript: String, hints: TranscriptHints) async throws -> String {
    try await complete(
      schemaName: "transcript", schema: ClaudePlanSchema.cleanupSchema,
      prompt: ClaudePlanSchema.cleanupPrompt(transcript, hints: hints), screenshot: nil,
      system: ClaudePlanSchema.cleanupJSONSystem, accept: ClaudePlanSchema.cleanedText)
  }
}

extension ChatCompletionsReasoningModel {
  public func readCalendar(_ request: CalendarReadRequest) async throws -> CalendarReadReply {
    try await complete(
      schemaName: "calendar_read", schema: ClaudePlanSchema.calendarSchema,
      prompt: ClaudePlanSchema.calendarPrompt(request), screenshot: request.screenshot,
      system: ClaudePlanSchema.calendarRules + "\nAnswer only with the JSON object the response schema describes.") {
        try $0.decode(CalendarReadReply.self)
      }
  }

  public func nextTerminalMove(_ request: TerminalRequest) async throws -> TerminalMove {
    try await complete(
      schemaName: "command", schema: ClaudePlanSchema.terminalSchema,
      prompt: ClaudePlanSchema.terminalPrompt(request), screenshot: nil,
      system: ClaudePlanSchema.terminalJSONSystem, accept: ClaudePlanSchema.terminalMove)
  }

  public func generate(_ request: GenerationRequest) async throws -> String {
    try await complete(
      schemaName: "text", schema: ClaudePlanSchema.cleanupSchema,
      prompt: ClaudePlanSchema.generatePrompt(request), screenshot: request.screenshot,
      system: ClaudePlanSchema.generateJSONSystem, accept: ClaudePlanSchema.cleanedText)
  }
}

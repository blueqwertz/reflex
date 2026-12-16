import Foundation
import ReflexCore

/// System 2 on Claude's Messages API behind `ReasoningModel` (HANDOFF §6.2, §11).
///
/// `plan()` and `repair()` each offer one strict tool whose schema is our `Plan` / `PlanPatch`.
/// Current Claude models reject forced `tool_choice`, so the request uses `auto` with at most one
/// call and the prompt names the tool; the adapter checks that the call was made. If the input
/// fails our own validation, the error goes back as an `is_error` tool result and the model gets
/// `validationRetries` (default 1) more turns. Assistant content is echoed back unchanged, so
/// thinking blocks stay valid.
///
/// Settings (`settings.reasoning`): `modelId`, `endpoint`, `parameters`:
/// `maxTokens` (8192), `timeoutSeconds` (90), `anthropicVersion` (2026-10-21), `retries` (2,
/// network/rate limit), `validationRetries` (1), `effort` (sent as `output_config.effort`),
/// `betas` (comma-separated `anthropic-beta`), `fallbacks` (`default`, or comma-separated model
/// ids; needs the matching beta), `thinking` (`adaptive`, `disabled`, …; sent as `thinking.type`,
/// omitted when unset), `cache` (`off` drops the prompt-cache breakpoint on the system block; tools
/// and system are static, so by default they are cached).
public struct ClaudeReasoningModel: ReasoningModel {
  public let descriptor: ModelDescriptor

  private let endpoint: URL
  private let apiKey: String
  private let transport: any HTTPTransport
  private let maxTokens: Int
  private let timeout: TimeInterval
  private let version: String
  private let retries: Int
  private let validationRetries: Int
  private let effort: String?
  private let betas: [String]
  private let fallbacks: JSONValue?
  private let thinking: String?
  private let cacheSystem: Bool
  private let sleep: @Sendable (Double) async throws -> Void
  private let log = ReflexLog.logger("claude")

  public init(
    settings: ModelSettings, apiKey: String?, transport: any HTTPTransport = URLSessionTransport(),
    sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
  ) throws {
    guard let apiKey, !apiKey.isEmpty else { throw ProviderError.missingAPIKey(SecretKey.anthropic.displayName) }
    guard let raw = settings.endpoint, let endpoint = URL(string: raw) else {
      throw ProviderError.misconfigured("reasoning endpoint missing")
    }
    guard !settings.modelId.isEmpty else { throw ProviderError.misconfigured("reasoning model id missing") }
    self.endpoint = endpoint
    self.apiKey = apiKey
    self.transport = transport
    self.sleep = sleep
    maxTokens = settings.intParameter("maxTokens") ?? 8192
    timeout = settings.doubleParameter("timeoutSeconds") ?? 90
    version = settings.parameter("anthropicVersion") ?? "2026-10-21"
    retries = settings.intParameter("retries") ?? 2
    validationRetries = settings.intParameter("validationRetries") ?? 1
    effort = settings.parameter("effort").flatMap { $0.isEmpty ? nil : $0 }
    betas = Self.list(settings.parameter("betas"))
    fallbacks = Self.fallbacks(settings.parameter("fallbacks"))
    thinking = settings.parameter("thinking").flatMap { $0.isEmpty ? nil : $0 }
    cacheSystem = settings.parameter("cache") != "off"
    descriptor = ModelDescriptor(role: .reasoning, provider: settings.provider, modelId: settings.modelId)
  }

  public func plan(request: String, context: ReasoningContext) async throws -> Plan {
    let prompt = ClaudePlanSchema.planPrompt(request: request, context: context)
    return try await callTool(
      ClaudePlanSchema.planToolDefinition, name: ClaudePlanSchema.planTool,
      content: Self.userContent(prompt, screenshot: context.screenshot)
    ) { input in
      let plan = try input.decode(Plan.self)
      try plan.validate()
      return plan
    }
  }

  public func repair(_ request: RepairRequest) async throws -> PlanPatch {
    let prompt = ClaudePlanSchema.repairPrompt(request)
    return try await callTool(
      ClaudePlanSchema.repairToolDefinition, name: ClaudePlanSchema.repairTool,
      content: Self.userContent(prompt, screenshot: request.context.screenshot)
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

  // MARK: The tool loop

  private func callTool<T: Sendable>(
    _ tool: JSONValue, name: String, content: [JSONValue], system: String = ClaudePlanSchema.system,
    accept: (JSONValue) throws -> T
  ) async throws -> T {
    var messages: [JSONValue] = [["role": "user", "content": .array(content)]]
    var lastProblem = ""
    for turn in 0...validationRetries {
      let response = try await send(makeHTTPRequest(messages: messages, tool: tool, system: system))
      let reply = try Self.decodeReply(response.body)
      if let u = reply.usage {
        log.notice(
          "\(descriptor.modelId) \(name): in \(u.input) + cache read \(u.cacheRead) / write \(u.cacheWrite), out \(u.output)")
      }
      switch reply.stopReason {
      case "refusal":
        throw ProviderError.refused(reply.refusalCategory ?? "unspecified")
      case "max_tokens":
        throw ProviderError.badResponse("output cut off at maxTokens (\(maxTokens))")
      default:
        break
      }
      messages.append(["role": "assistant", "content": .array(reply.content)])
      guard let call = reply.toolUse(named: name) else {
        lastProblem = "no \(name) call"
        log.notice("turn \(turn): model answered without calling the tool")
        messages.append(["role": "user", "content": .array([["type": "text", "text": .string("Call \(name) now.")]])])
        continue
      }
      do {
        return try accept(call.input)
      } catch {
        lastProblem = Self.describe(error)
        log.notice("turn \(turn): tool input rejected: \(lastProblem)")
        messages.append([
          "role": "user",
          "content": .array([[
            "type": "tool_result", "tool_use_id": .string(call.id), "is_error": true,
            "content": .string("Rejected: \(lastProblem). Call \(name) again with a corrected input."),
          ]]),
        ])
      }
    }
    throw ProviderError.badResponse("\(name) still invalid after \(validationRetries) retry: \(lastProblem)")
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
      // Anthropic answers 529 when overloaded; `from` maps every 5xx to `.overloaded`.
      if let error = ProviderError.from(response) { throw error }
      return response
    }
  }

  // MARK: Encoding (internal for tests)

  func makeHTTPRequest(
    messages: [JSONValue], tool: JSONValue, system: String = ClaudePlanSchema.system
  ) throws -> HTTPRequest {
    var body: [String: JSONValue] = [
      "model": .string(descriptor.modelId),
      "max_tokens": .number(Double(maxTokens)),
      "system": Self.systemBlocks(cache: cacheSystem, text: system),
      "messages": .array(messages),
      "tools": [tool],
      "tool_choice": ["type": "auto", "disable_parallel_tool_use": true],
    ]
    if let effort { body["output_config"] = ["effort": .string(effort)] }
    if let fallbacks { body["fallbacks"] = fallbacks }
    if let thinking { body["thinking"] = ["type": .string(thinking)] }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    var headers = [
      "x-api-key": apiKey, "anthropic-version": version, "content-type": "application/json",
      "accept": "application/json",
    ]
    if !betas.isEmpty { headers["anthropic-beta"] = betas.joined(separator: ",") }
    return HTTPRequest(url: endpoint, headers: headers, body: try encoder.encode(JSONValue.object(body)), timeout: timeout)
  }

  /// Tools render before system, so one breakpoint on the system block caches both.
  static func systemBlocks(cache: Bool, text: String = ClaudePlanSchema.system) -> JSONValue {
    var block: [String: JSONValue] = ["type": "text", "text": .string(text)]
    if cache { block["cache_control"] = ["type": "ephemeral"] }
    return [.object(block)]
  }

  static func userContent(_ text: String, screenshot: ImageAsset?) -> [JSONValue] {
    var blocks: [JSONValue] = []
    if let image = screenshot {
      blocks.append([
        "type": "image",
        "source": ["type": "base64", "media_type": .string(image.mediaType), "data": .string(image.data.base64EncodedString())],
      ])
    }
    blocks.append(["type": "text", "text": .string(text)])
    return blocks
  }

  // MARK: Decoding (internal for tests)

  struct Reply {
    var content: [JSONValue]
    var stopReason: String?
    var refusalCategory: String?
    var usage: Usage?

    func toolUse(named name: String) -> (id: String, input: JSONValue)? {
      for block in content where block["type"]?.stringValue == "tool_use" && block["name"]?.stringValue == name {
        if let id = block["id"]?.stringValue, let input = block["input"] { return (id, input) }
      }
      return nil
    }
  }

  /// Token usage of one response, as the Messages API reports it.
  public struct Usage: Equatable, Sendable {
    public var input = 0
    public var cacheRead = 0
    public var cacheWrite = 0
    public var output = 0

    public init(input: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0, output: Int = 0) {
      self.input = input
      self.cacheRead = cacheRead
      self.cacheWrite = cacheWrite
      self.output = output
    }

    init?(_ value: JSONValue?) {
      guard let value, case .object = value else { return nil }
      func n(_ key: String) -> Int { value[key]?.intValue ?? 0 }
      self.init(
        input: n("input_tokens"), cacheRead: n("cache_read_input_tokens"),
        cacheWrite: n("cache_creation_input_tokens"), output: n("output_tokens"))
    }

    public static func += (lhs: inout Usage, rhs: Usage) {
      lhs.input += rhs.input
      lhs.cacheRead += rhs.cacheRead
      lhs.cacheWrite += rhs.cacheWrite
      lhs.output += rhs.output
    }
  }

  /// The usage in a Messages API response body, if any (for meters and benches).
  public static func usage(in body: Data) -> Usage? {
    (try? decodeReply(body))?.usage
  }

  static func decodeReply(_ body: Data) throws -> Reply {
    guard let value = try? JSONDecoder().decode(JSONValue.self, from: body),
      let content = value["content"]?.arrayValue
    else { throw ProviderError.badResponse("not a Messages API response") }
    return Reply(
      content: content, stopReason: value["stop_reason"]?.stringValue,
      refusalCategory: value["stop_details"]?["category"]?.stringValue, usage: Usage(value["usage"]))
  }

  static func describe(_ error: any Error) -> String {
    switch error {
    case let e as PlanValidationError: e.description
    case DecodingError.keyNotFound(let key, let ctx):
      "missing \((ctx.codingPath + [key]).map(\.stringValue).joined(separator: "."))"
    case DecodingError.typeMismatch(_, let ctx), DecodingError.valueNotFound(_, let ctx),
      DecodingError.dataCorrupted(let ctx):
      "bad value at \(ctx.codingPath.map(\.stringValue).joined(separator: ".")): \(ctx.debugDescription)"
    default: "\(error)"
    }
  }

  static func list(_ raw: String?) -> [String] {
    (raw ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  static func fallbacks(_ raw: String?) -> JSONValue? {
    let items = list(raw)
    if items.isEmpty { return nil }
    if items == ["default"] { return "default" }
    return .array(items.map { ["model": .string($0)] })
  }
}

extension ClaudeReasoningModel: TranscriptCleaning {
  public func clean(_ transcript: String, hints: TranscriptHints) async throws -> String {
    try await callTool(
      ClaudePlanSchema.cleanupToolDefinition, name: ClaudePlanSchema.cleanupTool,
      content: Self.userContent(ClaudePlanSchema.cleanupPrompt(transcript, hints: hints), screenshot: nil),
      system: ClaudePlanSchema.cleanupSystem, accept: ClaudePlanSchema.cleanedText)
  }
}

extension ClaudeReasoningModel {
  public func readCalendar(_ request: CalendarReadRequest) async throws -> CalendarReadReply {
    try await callTool(
      ClaudePlanSchema.calendarToolDefinition, name: ClaudePlanSchema.calendarTool,
      content: Self.userContent(ClaudePlanSchema.calendarPrompt(request), screenshot: request.screenshot),
      system: ClaudePlanSchema.calendarRules + "\nAnswer only by calling the tool.") {
        try $0.decode(CalendarReadReply.self)
      }
  }

  public func nextTerminalMove(_ request: TerminalRequest) async throws -> TerminalMove {
    try await callTool(
      ClaudePlanSchema.terminalToolDefinition, name: ClaudePlanSchema.terminalTool,
      content: Self.userContent(ClaudePlanSchema.terminalPrompt(request), screenshot: nil),
      system: ClaudePlanSchema.terminalSystem, accept: ClaudePlanSchema.terminalMove)
  }

  public func generate(_ request: GenerationRequest) async throws -> String {
    try await callTool(
      ClaudePlanSchema.generateToolDefinition, name: ClaudePlanSchema.generateTool,
      content: Self.userContent(ClaudePlanSchema.generatePrompt(request), screenshot: request.screenshot),
      system: ClaudePlanSchema.generateSystem, accept: ClaudePlanSchema.cleanedText)
  }
}

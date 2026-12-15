import Foundation
import ReflexCore
import Testing

@testable import Minds

@Suite struct ClaudeReasoningModelTests {
  static let settings = ReflexSettings.defaultReasoning

  func model(_ transport: FakeTransport, settings: ModelSettings = Self.settings) throws -> ClaudeReasoningModel {
    try ClaudeReasoningModel(settings: settings, apiKey: "test-key", transport: transport, sleep: { _ in })
  }

  static func ok(_ name: String) throws -> Result<HTTPResponse, any Error> {
    .success(HTTPResponse(status: 200, body: try fixture("claude/\(name)")))
  }

  static let screenshot = ImageAsset(ref: "screen", data: Data([0xFF, 0xD8, 0xFF]), format: .jpeg, pixelWidth: 800, pixelHeight: 600)
  static let context = ReasoningContext(
    frontmostApp: "Finder", windowTitle: "Schreibtisch", runningApps: ["Finder", "Notizen"],
    visibleElements: ["AXButton 'Neu' · Toolbar · x=10,y=20"], screenshot: screenshot,
    now: Date(timeIntervalSince1970: 1_800_000_000))

  @Test func missingKeyAndEndpointFail() {
    #expect(throws: ProviderError.missingAPIKey(SecretKey.anthropic.displayName)) {
      try ClaudeReasoningModel(settings: Self.settings, apiKey: nil, transport: FakeTransport([]))
    }
    var s = Self.settings
    s.endpoint = nil
    #expect(throws: ProviderError.misconfigured("reasoning endpoint missing")) {
      try ClaudeReasoningModel(settings: s, apiKey: "test-key", transport: FakeTransport([]))
    }
  }

  @Test func planRequestShape() async throws {
    let transport = FakeTransport([try Self.ok("plan-response.json")])
    let plan = try await model(transport).plan(request: "Neue Notiz Einkaufen", context: Self.context)
    #expect(plan.steps.map(\.id) == ["s1", "s2", "s3"])
    #expect(plan.steps[0].action == .openApp(bundleId: "com.apple.Notes").with(appName: "Notizen"))
    #expect(plan.steps[2].target?.roleHint == "AXTextArea")

    let request = try #require(await transport.requests.first)
    #expect(request.url.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(request.headers["x-api-key"] == "test-key")
    #expect(request.headers["anthropic-version"] == "2026-10-21")
    #expect(request.headers["anthropic-beta"] == "server-side-fallback-2026-07-01")
    #expect(request.redactedHeaders["x-api-key"] == "<redacted>")
    #expect(request.timeout == 90)

    let body = try json(request.body)
    #expect(body["model"] as? String == "claude-sonnet-5-5")
    #expect(body["max_tokens"] as? Int == 8192)
    #expect(body["temperature"] == nil)
    #expect(body["fallbacks"] as? String == "default")
    #expect((body["output_config"] as? NSDictionary)?["effort"] as? String == "medium")
    let choice = try #require(body["tool_choice"] as? NSDictionary)
    #expect(choice["type"] as? String == "auto")
    #expect(choice["disable_parallel_tool_use"] as? Bool == true)
    let tools = try #require(body["tools"] as? [NSDictionary])
    #expect(tools.count == 1)
    #expect(tools[0]["name"] as? String == "submit_plan")
    #expect(tools[0]["strict"] as? Bool == true)

    let messages = try #require(body["messages"] as? [NSDictionary])
    #expect(messages.count == 1)
    let content = try #require(messages[0]["content"] as? [NSDictionary])
    #expect(content[0]["type"] as? String == "image")
    let source = try #require(content[0]["source"] as? NSDictionary)
    #expect(source["media_type"] as? String == "image/jpeg")
    #expect(source["data"] as? String == Data([0xFF, 0xD8, 0xFF]).base64EncodedString())
    let text = try #require(content[1]["text"] as? String)
    #expect(text.contains("User request: Neue Notiz Einkaufen"))
    #expect(text.contains("Frontmost app: Finder"))
    #expect(text.contains("AXButton 'Neu'"))
  }

  @Test func strictSchemaIsClosedAndFullyRequired() throws {
    func check(_ value: JSONValue, path: String) {
      switch value {
      case .object(let o):
        if o["type"] == "object" {
          #expect(o["additionalProperties"] == .bool(false), "\(path) must be closed")
          var keys: Set<String> = []
          if case .object(let props)? = o["properties"] { keys = Set(props.keys) }
          let required: Set<String> = Set(o["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
          #expect(required == keys, "\(path) must require every property")
        }
        for (k, v) in o { check(v, path: path + "." + k) }
      case .array(let a): for (i, v) in a.enumerated() { check(v, path: "\(path)[\(i)]") }
      default: break
      }
    }
    check(ClaudePlanSchema.plan, path: "plan")
    check(ClaudePlanSchema.patch, path: "patch")
    // Every ActionKind is offered.
    let kinds = ClaudePlanSchema.action["properties"]?["kind"]?["enum"]?.arrayValue?.compactMap(\.stringValue)
    #expect(kinds == ActionKind.allCases.map(\.rawValue))
  }

  // The API rejects a strict tool with more than 16 union-typed parameters (400 on every repair
  // in the Mac test, because the patch nested a full step plus four nullable fields).
  @Test func strictToolsStayWithinUnionLimit() {
    #expect(ClaudePlanSchema.unionCount(ClaudePlanSchema.plan) <= 16)
    #expect(ClaudePlanSchema.unionCount(ClaudePlanSchema.patch) <= 16)
  }

  @Test func emptyPatchFieldsBecomeNil() {
    let patch = ClaudePlanSchema.normalized(
      PlanPatch(decision: .abort, fromStepId: "", steps: [], question: " ", reason: "Geht nicht"))
    #expect(patch.fromStepId == nil)
    #expect(patch.steps == nil)
    #expect(patch.question == nil)
    #expect(patch.reason == "Geht nicht")
  }

  @Test func invalidPlanIsSentBackOnceThenAccepted() async throws {
    let transport = FakeTransport([try Self.ok("plan-invalid-response.json"), try Self.ok("plan-response.json")])
    let plan = try await model(transport).plan(request: "x", context: ReasoningContext())
    #expect(plan.steps.count == 3)
    let requests = await transport.requests
    #expect(requests.count == 2)
    let messages = try #require(try json(requests[1].body)["messages"] as? [NSDictionary])
    #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
    let result = try #require((messages[2]["content"] as? [NSDictionary])?.first)
    #expect(result["type"] as? String == "tool_result")
    #expect(result["tool_use_id"] as? String == "toolu_fixture_bad")
    #expect(result["is_error"] as? Bool == true)
    #expect((result["content"] as? String)?.contains("step s1 acts on an element but has no target") == true)
  }

  @Test func assistantContentIsEchoedUnchanged() async throws {
    let transport = FakeTransport([try Self.ok("text-only-response.json"), try Self.ok("plan-response.json")])
    _ = try await model(transport).plan(request: "x", context: ReasoningContext())
    let messages = try #require(try json(await transport.requests[1].body)["messages"] as? [NSDictionary])
    let echoed = try #require(messages[1]["content"] as? [NSDictionary])
    #expect(echoed.first?["text"] as? String == "Ich lege die Notiz an.")
    let nudge = try #require((messages[2]["content"] as? [NSDictionary])?.first)
    #expect(nudge["text"] as? String == "Call submit_plan now.")
  }

  @Test func twoInvalidAnswersFail() async throws {
    let transport = FakeTransport([try Self.ok("plan-invalid-response.json"), try Self.ok("plan-invalid-response.json")])
    await #expect(throws: ProviderError.self) {
      try await model(transport).plan(request: "x", context: ReasoningContext())
    }
    #expect(await transport.requests.count == 2)
  }

  @Test func validationRetriesComeFromSettings() async throws {
    var s = Self.settings
    s.parameters["validationRetries"] = "0"
    let transport = FakeTransport([try Self.ok("text-only-response.json"), try Self.ok("plan-response.json")])
    await #expect(throws: ProviderError.self) {
      try await model(transport, settings: s).plan(request: "x", context: ReasoningContext())
    }
    #expect(await transport.requests.count == 1)
  }

  @Test func refusalIsReported() async throws {
    let transport = FakeTransport([try Self.ok("refusal-response.json")])
    await #expect(throws: ProviderError.refused("cyber")) {
      try await model(transport).plan(request: "x", context: ReasoningContext())
    }
  }

  @Test func overloadIsRetriedThenSucceeds() async throws {
    let transport = FakeTransport([
      .success(HTTPResponse(status: 529, body: try fixture("claude/error-overloaded.json"))),
      try Self.ok("plan-response.json"),
    ])
    let plan = try await model(transport).plan(request: "x", context: ReasoningContext())
    #expect(plan.steps.count == 3)
  }

  @Test func badRequestIsNotRetried() async throws {
    let transport = FakeTransport([
      .success(HTTPResponse(status: 400, body: try fixture("claude/error-invalid-request.json")))
    ])
    await #expect {
      try await model(transport).plan(request: "x", context: ReasoningContext())
    } throws: { error in
      guard case ProviderError.rejected(400, let detail) = error else { return false }
      return detail.contains("tool_choice")
    }
    #expect(await transport.requests.count == 1)
  }

  @Test func repairDecodesPatchAndAppliesIt() async throws {
    let transport = FakeTransport([try Self.ok("repair-response.json")])
    let plan = try ClaudeReasoningModel.decodeReply(try fixture("claude/plan-response.json")).toolUse(named: "submit_plan")!
      .input.decode(Plan.self)
    let repair = RepairRequest(
      userRequest: "Neue Notiz Einkaufen", plan: plan, currentStepId: "s2", reason: .postconditionFailed,
      completedStepIds: ["s1"], context: ReasoningContext(), decisionSummary: ["postcondition 0.12"])
    let patch = try await model(transport).repair(repair)
    #expect(patch.decision == .patch)
    #expect(patch.steps?.first?.action.path == ["Ablage", "Neue Notiz"])
    let patched = plan.applying(patch, currentStepId: "s2")
    #expect(patched.steps.map(\.id) == ["s1", "s2"])

    let body = try json(await transport.requests[0].body)
    #expect((body["tools"] as? [NSDictionary])?.first?["name"] as? String == "submit_repair")
    let text = try #require(((body["messages"] as? [NSDictionary])?.first?["content"] as? [NSDictionary])?.last?["text"] as? String)
    #expect(text.contains("Why it stopped: postconditionFailed"))
    #expect(text.contains("Steps done: s1"))
    #expect(text.contains("\"id\":\"s3\""))
  }

  @Test func fallbacksAndBetasFromSettings() throws {
    var s = Self.settings
    s.parameters["fallbacks"] = "claude-sonnet-5"
    s.parameters["betas"] = ""
    s.parameters.removeValue(forKey: "effort")
    s.modelId = "claude-haiku-5-5"
    let request = try model(FakeTransport([]), settings: s).makeHTTPRequest(messages: [], tool: ClaudePlanSchema.planToolDefinition)
    let body = try json(request.body)
    #expect(body["model"] as? String == "claude-haiku-5-5")
    #expect((body["fallbacks"] as? [NSDictionary])?.first?["model"] as? String == "claude-sonnet-5")
    #expect(body["output_config"] == nil)
    #expect(request.headers["anthropic-beta"] == nil)
  }

  @Test func systemIsCachedAndThinkingFromSettings() throws {
    let plain = try json(model(FakeTransport([])).makeHTTPRequest(messages: [], tool: ClaudePlanSchema.planToolDefinition).body)
    let system = try #require(plain["system"] as? [NSDictionary])
    #expect(system.count == 1)
    #expect((system[0]["cache_control"] as? NSDictionary)?["type"] as? String == "ephemeral")
    #expect(system[0]["text"] as? String == ClaudePlanSchema.system)
    #expect(plain["thinking"] == nil)

    var s = Self.settings
    s.parameters["cache"] = "off"
    s.parameters["thinking"] = "disabled"
    let body = try json(model(FakeTransport([]), settings: s).makeHTTPRequest(messages: [], tool: ClaudePlanSchema.planToolDefinition).body)
    #expect((body["system"] as? [NSDictionary])?.first?["cache_control"] == nil)
    #expect((body["thinking"] as? NSDictionary)?["type"] as? String == "disabled")
  }

  @Test func usageIsDecoded() throws {
    let body = Data(#"{"content":[],"stop_reason":"end_turn","usage":{"input_tokens":120,"cache_read_input_tokens":2048,"cache_creation_input_tokens":0,"output_tokens":310}}"#.utf8)
    let reply = try ClaudeReasoningModel.decodeReply(body)
    #expect(reply.usage == ClaudeReasoningModel.Usage(input: 120, cacheRead: 2048, cacheWrite: 0, output: 310))
  }

  @Test func jsonValueRoundTripKeepsIntegers() throws {
    let data = Data(#"{"a":3,"b":2.5,"c":[true,null,"x"]}"#.utf8)
    let value = try JSONDecoder().decode(JSONValue.self, from: data)
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(String(decoding: try encoder.encode(value), as: UTF8.self) == #"{"a":3,"b":2.5,"c":[true,null,"x"]}"#)
  }
}

extension Action {
  fileprivate func with(appName: String) -> Action {
    var a = self
    a.appName = appName
    return a
  }
}

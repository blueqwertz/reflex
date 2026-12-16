import Foundation
import ReflexCore
import Testing

@testable import Minds

@Suite struct ChatCompletionsReasoningModelTests {
  static let settings = ReflexSettings.defaultPlanner

  static func reply(_ content: String, finish: String = "stop") -> Result<HTTPResponse, any Error> {
    let body: [String: Any] = [
      "provider": "Fireworks",
      "choices": [["message": ["role": "assistant", "content": content], "finish_reason": finish]],
      "usage": ["prompt_tokens": 900, "completion_tokens": 300, "prompt_tokens_details": ["cached_tokens": 600]],
    ]
    return .success(HTTPResponse(status: 200, body: try! JSONSerialization.data(withJSONObject: body)))
  }

  static let planJSON = #"""
    {"goal":"Tab öffnen","steps":[
      {"id":"s1","intent":"Obsidian öffnen","action":{"kind":"open_app","bundleId":"md.obsidian","appName":"Obsidian","text":null,"value":null,"keys":null,"path":null,"direction":null,"amount":null,"url":null,"seconds":null},"target":null,"precondition":null,"postcondition":"Obsidian ist vorne","risk":"none"},
      {"id":"s2","intent":"Neuer Tab","action":{"kind":"key","bundleId":null,"appName":null,"text":null,"value":null,"keys":"cmd+t","path":null,"direction":null,"amount":null,"url":null,"seconds":null},"target":null,"precondition":null,"postcondition":"Ein neuer Tab ist offen","risk":"none"}]}
    """#

  func model(_ transport: FakeTransport, settings: ModelSettings = Self.settings) throws -> ChatCompletionsReasoningModel {
    try ChatCompletionsReasoningModel(settings: settings, apiKey: "test-key", transport: transport, sleep: { _ in })
  }

  @Test func openRouterRequestShape() async throws {
    let transport = FakeTransport([Self.reply(Self.planJSON)])
    let plan = try await model(transport).plan(request: "Öffne obsidian tab", context: ReasoningContext(frontmostApp: "Terminal"))
    #expect(plan.steps.map(\.action.kind) == [.openApp, .key])
    let request = try #require(await transport.requests.first)
    #expect(request.headers["authorization"] == "Bearer test-key")
    let body = try json(request.body)
    #expect(body["model"] as? String == "deepseek/deepseek-v4.1-flash-1214")
    #expect(body["max_tokens"] as? Int == 4096)
    #expect(body["max_completion_tokens"] == nil)
    #expect((body["reasoning"] as? NSDictionary)?["effort"] as? String == "none")
    let provider = try #require(body["provider"] as? NSDictionary)
    #expect(provider["order"] as? [String] == ["fireworks/ultrafast", "particle-ai/us/fast", "modal/fast"])
    #expect(provider["require_parameters"] as? Bool == true)
    let format = try #require(body["response_format"] as? NSDictionary)
    #expect(format["type"] as? String == "json_schema")
    #expect((format["json_schema"] as? NSDictionary)?["strict"] as? Bool == true)
    let messages = try #require(body["messages"] as? [NSDictionary])
    #expect(messages[0]["role"] as? String == "system")
    #expect(messages[1]["content"] is String)  // no screenshot, plain text
  }

  @Test func cerebrasStyleAndSchemaInPrompt() throws {
    var s = Self.settings
    s.provider = "cerebras"
    s.parameters = ["reasoningEffort": "none", "responseFormat": "none"]
    let request = try model(FakeTransport([]), settings: s).makeHTTPRequest(
      messages: [["role": "system", "content": "x"]], schemaName: "plan", schema: ClaudePlanSchema.plan)
    let body = try json(request.body)
    #expect(body["reasoning_effort"] as? String == "none")
    #expect(body["max_completion_tokens"] as? Int == 4096)
    #expect(body["response_format"] == nil)
    #expect(body["provider"] == nil)
    #expect(ChatCompletionsReasoningModel.secretKey(for: s) == .cerebras)
    #expect(ChatCompletionsReasoningModel.secretKey(for: Self.settings) == .openrouter)
  }

  @Test func screenshotGoesAsDataURL() {
    let image = ImageAsset(ref: "screen", data: Data([0xFF, 0xD8]), format: .jpeg, pixelWidth: 10, pixelHeight: 10)
    let content = ChatCompletionsReasoningModel.userContent("hi", screenshot: image)
    #expect(content.arrayValue?.last?["image_url"]?["url"]?.stringValue == "data:image/jpeg;base64,/9g=")
  }

  @Test func calendarReadSendsTheWeekScreenshotAndAccessibilityTextTogether() async throws {
    let transport = FakeTransport([Self.reply(#"{"next":"answer","text":"Morgen von 12:00 bis 14:00 Uhr.","date":""}"#)])
    let image = ImageAsset(ref: "week", data: Data([0xFF, 0xD8]), format: .jpeg, pixelWidth: 800, pixelHeight: 600)
    let result = try await model(transport).readCalendar(
      CalendarReadRequest(request: "Morgen 2h freien Slot finden", timezone: "Europe/Vienna",
                          content: ["Week · Thursday · 08:00–18:00"], screenshot: image))
    #expect(result.next == .answer)
    let request = try #require(await transport.requests.first)
    let body = try json(request.body)
    let messages = try #require(body["messages"] as? [NSDictionary])
    let parts = try #require(messages[1]["content"] as? [NSDictionary])
    let prompt = try #require(parts.first?["text"] as? String)
    #expect(prompt.contains("Morgen 2h freien Slot finden"))
    #expect(prompt.contains("Europe/Vienna"))
    #expect(prompt.contains("Week · Thursday · 08:00–18:00"))
    #expect((parts.last?["image_url"] as? NSDictionary)?["url"] as? String == "data:image/jpeg;base64,/9g=")
  }

  @Test func invalidAnswerIsSentBackOnce() async throws {
    let fenced = "```json\n" + Self.planJSON + "\n```"
    let transport = FakeTransport([Self.reply(#"{"goal":"x","steps":[]}"#), Self.reply(fenced)])
    let plan = try await model(transport).plan(request: "r", context: ReasoningContext())
    #expect(plan.steps.count == 2)
    let second = try json(await transport.requests[1].body)
    let messages = try #require(second["messages"] as? [NSDictionary])
    #expect(messages.count == 4)
    #expect((messages[3]["content"] as? String)?.hasPrefix("Rejected:") == true)
  }

  @Test func cutOffAnswerFails() async throws {
    let transport = FakeTransport([Self.reply("{", finish: "length")])
    await #expect(throws: ProviderError.self) { try await model(transport).plan(request: "r", context: ReasoningContext()) }
  }

  @Test func usageCountsCachedApart() throws {
    let body = try Self.reply("{}").get().body
    #expect(ChatCompletionsReasoningModel.usage(in: body) == .init(input: 300, cacheRead: 600, cacheWrite: 0, output: 300))
  }
}

/// Phase 8: model lists from a provider's models endpoint.
@Suite struct ProviderModelsTests {
  @Test func parsesSortsAndStripsGooglePrefix() async throws {
    let body = Data(#"{"data":[{"id":"models/gemini-x"},{"id":"b"},{"id":"a"},{"id":"a"}]}"#.utf8)
    let transport = FakeTransport(body: body)
    let info = try #require(ProviderCatalog.info("google"))
    let ids = try await ProviderModels.list(info, apiKey: "k", transport: transport)
    #expect(ids == ["a", "b", "gemini-x"])
    let request = try #require(await transport.requests.first)
    #expect(request.headers["authorization"] == "Bearer k")
  }

  @Test func anthropicUsesApiKeyHeader() async throws {
    let transport = FakeTransport(body: Data(#"{"data":[{"id":"claude-a"}]}"#.utf8))
    let info = try #require(ProviderCatalog.info("anthropic"))
    #expect(try await ProviderModels.list(info, apiKey: "k", transport: transport) == ["claude-a"])
    let request = try #require(await transport.requests.first)
    #expect(request.headers["x-api-key"] == "k")
    #expect(request.url.query == "limit=1000")
  }
}

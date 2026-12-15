import Foundation
import Testing

@testable import Minds
@testable import ReflexCore

private let settings = ModelSettings(
  provider: "typesafe", modelId: "jev-latest", endpoint: "https://api.typesafe.ai/v1/systemone",
  parameters: ["timeoutSeconds": "10"])

private func stepRequest() -> DecisionRequest {
  DecisionRequest(
    state: "App: Notizen",
    questions: [
      Question(
        id: "grounding", instructions: "Welches Element ist „Neue Notiz“?",
        kind: .choice([
          ChoiceOption("e2", "AXButton 'Neue Notiz' · Toolbar · x=812,y=44"),
          ChoiceOption("none", "Keine der Optionen passt"),
        ])),
      Question(
        id: "precondition", instructions: "Ist die App Notizen im Vordergrund?",
        kind: .yesNo(whenTrue: "Notizen ist bereit")),
      Question(
        id: "risk", instructions: "Wie riskant ist der Klick?", kind: .score(["harmlos", "umkehrbar", "nicht umkehrbar"])),
    ])
}

private func image(_ ref: String = "screenshot", width: Int = 800, height: Int = 600, bytes: Int = 100) -> ImageAsset {
  ImageAsset(ref: ref, data: Data(repeating: 7, count: bytes), format: .png, pixelWidth: width, pixelHeight: height)
}

private func model(_ transport: any HTTPTransport, _ s: ModelSettings = settings) throws -> JevDecisionModel {
  try JevDecisionModel(settings: s, apiKey: "test-key", transport: transport, sleep: { _ in })
}

@Suite struct JevEncodingTests {
  @Test func encodesQuestionsAsDocumented() throws {
    let m = try model(FakeTransport(body: Data()))
    let http = try m.makeHTTPRequest(stepRequest())
    #expect(http.url.absoluteString == "https://api.typesafe.ai/v1/systemone")
    #expect(http.method == "POST")
    #expect(http.timeout == 10)
    #expect(http.headers["Content-Type"] == "application/json")
    #expect(http.headers["Authorization"] == "Bearer test-key")
    #expect(http.headers["TypeSafe-Danger-Zone-Images"] == nil)
    #expect(try json(http.body) == json(fixture("jev/step-request.json")))
  }

  @Test func imagesGoBase64AndAreReferenced() throws {
    let m = try model(FakeTransport(body: Data()))
    var request = stepRequest()
    request.images = [image()]
    let http = try m.makeHTTPRequest(request)
    #expect(http.headers["TypeSafe-Danger-Zone-Images"] == "true")
    let body = try json(http.body)
    let asset = (body["assets"] as! NSDictionary)["screenshot"] as! NSDictionary
    #expect(asset["type"] as? String == "image")
    #expect(asset["format"] as? String == "png")
    #expect(asset["data_base64"] as? String == Data(repeating: 7, count: 100).base64EncodedString())
    // Not mentioned anywhere: the state names it.
    #expect((body["state"] as! String).hasSuffix("Bilder: screenshot"))
  }

  @Test func boxQuestionNamesItsImageAndSetsTheHeader() throws {
    let m = try model(FakeTransport(body: Data()))
    let request = DecisionRequest(
      state: "Zielfenster", images: [image("shot1")],
      questions: [Question(id: "box", instructions: "Wo ist der Senden-Knopf?", kind: .box(imageRef: "shot1"))])
    let http = try m.makeHTTPRequest(request)
    let body = try json(http.body)
    let q = (body["questions"] as! NSDictionary)["box"] as! NSDictionary
    #expect(q["type"] as? String == "box")
    #expect(q["instructions"] as? String == "Wo ist der Senden-Knopf? (Bild: shot1)")
    #expect(q["criteria"] == nil)
    #expect(body["state"] as? String == "Zielfenster")
    #expect(http.headers["TypeSafe-Danger-Zone-Images"] == "true")
  }

  @Test func multipartWhenConfigured() throws {
    var s = settings
    s.parameters["imageTransport"] = "multipart"
    let m = try model(FakeTransport(body: Data()), s)
    var request = stepRequest()
    request.images = [image()]
    let http = try m.makeHTTPRequest(request)
    let contentType = try #require(http.headers["Content-Type"])
    #expect(contentType.hasPrefix("multipart/form-data; boundary="))
    let text = String(decoding: http.body, as: UTF8.self)
    #expect(text.contains("Content-Disposition: form-data; name=\"request\""))
    #expect(text.contains("name=\"image-screenshot\"; filename=\"image-screenshot.png\""))
    #expect(text.contains("\"part\":\"image-screenshot\""))
    #expect(!text.contains("data_base64"))
    // The request part comes first.
    let requestIndex = text.range(of: "name=\"request\"")!.lowerBound
    let imageIndex = text.range(of: "name=\"image-screenshot\"")!.lowerBound
    #expect(requestIndex < imageIndex)
  }

  @Test func largeImagesSwitchToMultipart() throws {
    let m = try model(FakeTransport(body: Data()))
    var request = stepRequest()
    request.images = [image(bytes: JevDecisionModel.multipartAbove + 1)]
    let http = try m.makeHTTPRequest(request)
    #expect(http.headers["Content-Type"]!.hasPrefix("multipart/form-data"))
  }

  @Test func limitsAreCheckedBeforeSending() throws {
    let m = try model(FakeTransport(body: Data()))
    let tooMany = (0..<256).map { ChoiceOption("e\($0)") }
    #expect(throws: ProviderError.self) {
      try m.makeHTTPRequest(DecisionRequest(state: "s", questions: [Question(id: "g", instructions: "?", kind: .choice(tooMany))]))
    }
    #expect(throws: ProviderError.self) {
      try m.makeHTTPRequest(
        DecisionRequest(state: "s", questions: [Question(id: "r", instructions: "?", kind: .score((0..<11).map(String.init)))]))
    }
    var small = stepRequest()
    small.images = [image(width: 200, height: 600)]
    #expect(throws: ProviderError.self) { try m.makeHTTPRequest(small) }
    let orphanBox = DecisionRequest(
      state: "s", questions: [Question(id: "box", instructions: "?", kind: .box(imageRef: "missing"))])
    #expect(throws: ProviderError.self) { try m.makeHTTPRequest(orphanBox) }
  }

  @Test func needsAKey() {
    #expect(throws: ProviderError.missingAPIKey(SecretKey.typesafe.displayName)) {
      try JevDecisionModel(settings: settings, apiKey: nil)
    }
  }

  @Test func keyNeverInRedactedHeaders() throws {
    let http = try model(FakeTransport(body: Data())).makeHTTPRequest(stepRequest())
    #expect(http.redactedHeaders["Authorization"] == "<redacted>")
    #expect(!http.redactedHeaders.values.contains { $0.contains("test-key") })
  }
}

@Suite struct JevDecodingTests {
  @Test func decodesAllAnswerTypes() async throws {
    let transport = FakeTransport(body: try fixture("jev/step-response.json"))
    var request = stepRequest()
    request.images = [image()]
    request.questions.append(Question(id: "box", instructions: "Wo?", kind: .box(imageRef: "screenshot")))
    let result = try await model(transport).decide(request)
    #expect(result.answeredBy == "jev-1.14.0")
    #expect(result.usage == DecisionUsage(inputTokens: 812, outputTokens: 9))
    #expect(result["grounding"] == .choice(choice: "e2", confidence: 0.93, probabilities: ["e2": 0.95, "e6": 0.03, "none": 0.02]))
    #expect(result["precondition"]?.yesProbability == 0.97)
    #expect(result["risk"] == .score(score: 0.4, confidence: 0.81, probabilities: [0: 0.62, 1: 0.36, 2: 0.02]))
    #expect(result["box"] == .box(NormalizedBox(top: 0.2, bottom: 0.26, left: 0.61, right: 0.68), confidence: nil))
    let margin = try #require(result["grounding"]?.choiceMargin)
    #expect(abs(margin - 0.92) < 1e-9)
    #expect(await transport.requests.count == 1)
  }

  @Test func missingAnswerIsAnError() async throws {
    let body = Data(#"{"model":"jev-1.14.0","answers":{"grounding":{"type":"noul","noul":0.5}},"usage":{"input_tokens":1,"output_tokens":1}}"#.utf8)
    await #expect(throws: ProviderError.self) {
      try await model(FakeTransport(body: body)).decide(stepRequest())
    }
  }
}

@Suite struct JevErrorTests {
  @Test func validationErrorsCarryTheDetail() async throws {
    let transport = FakeTransport(status: 422, body: try fixture("jev/error-422.json"))
    do {
      _ = try await model(transport).decide(stepRequest())
      Issue.record("expected an error")
    } catch let error as ProviderError {
      #expect(error == .rejected(status: 422, detail: "body.questions.grounding.criteria: ensure this value has at most 255 items"))
    }
  }

  @Test func unauthorizedIsNotRetried() async throws {
    let transport = FakeTransport(status: 401, body: Data(#"{"detail":"bad key"}"#.utf8))
    await #expect(throws: ProviderError.unauthorized) { try await model(transport).decide(stepRequest()) }
    #expect(await transport.requests.count == 1)
  }

  @Test func overloadIsRetriedOnce() async throws {
    let ok = try fixture("jev/step-response.json")
    let transport = FakeTransport([
      .success(HTTPResponse(status: 529, body: Data(#"{"detail":"overloaded"}"#.utf8))),
      .success(HTTPResponse(status: 200, body: ok)),
    ])
    let result = try await model(transport).decide(stepRequest())
    #expect(result.answeredBy == "jev-1.14.0")
    #expect(await transport.requests.count == 2)
  }

  @Test func rateLimitGivesUpAfterTheRetries() async throws {
    let limited = HTTPResponse(status: 429, headers: ["Retry-After": "2"], body: Data())
    let transport = FakeTransport([.success(limited), .success(limited)])
    await #expect(throws: ProviderError.rateLimited(retryAfter: 2)) { try await model(transport).decide(stepRequest()) }
    #expect(await transport.requests.count == 2)
  }

  @Test func networkFailureIsATransportError() async throws {
    let transport = FakeTransport([.failure(URLError(.timedOut)), .failure(URLError(.timedOut))])
    do {
      _ = try await model(transport).decide(stepRequest())
      Issue.record("expected an error")
    } catch let error as ProviderError {
      if case .transport = error {} else { Issue.record("got \(error)") }
    }
  }
}

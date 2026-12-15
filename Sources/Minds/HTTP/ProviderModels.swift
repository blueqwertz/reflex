import Foundation
import ReflexCore

/// Loads a provider's model list (`GET modelsEndpoint`, `data[].id`) for the settings window
/// (Phase 8). Anthropic takes `x-api-key`; the OpenAI-compatible providers a bearer token.
public enum ProviderModels {
  public static func list(
    _ info: ProviderInfo, apiKey: String, transport: any HTTPTransport = URLSessionTransport()
  ) async throws -> [String] {
    guard let raw = info.modelsEndpoint, let url = URL(string: raw) else { return [] }
    var headers = ["accept": "application/json"]
    if info.api == .anthropicMessages {
      headers["x-api-key"] = apiKey
      headers["anthropic-version"] = "2023-06-01"
    } else {
      headers["authorization"] = "Bearer \(apiKey)"
    }
    var request = HTTPRequest(url: url, method: "GET", headers: headers, timeout: 15)
    if info.api == .anthropicMessages {
      request.url = URL(string: raw + "?limit=1000") ?? url
    }
    let response = try await transport.send(request)
    if let error = ProviderError.from(response) { throw error }
    return try parse(response.body)
  }

  static func parse(_ body: Data) throws -> [String] {
    guard let value = try? JSONDecoder().decode(JSONValue.self, from: body), let data = value["data"]?.arrayValue else {
      throw ProviderError.badResponse("not a model list")
    }
    // Google lists `models/gemini-…`; the chat endpoint takes the bare name.
    let ids = data.compactMap { $0["id"]?.stringValue }.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
    return Array(Set(ids)).sorted()
  }
}

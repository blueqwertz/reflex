import Foundation

/// Errors of the model providers, independent of the vendor. Messages never contain keys.
public enum ProviderError: Error, Equatable, Sendable, CustomStringConvertible {
  case missingAPIKey(String)
  case misconfigured(String)
  /// The request broke the provider's documented limits; caught before sending.
  case invalidRequest(String)
  /// 400 / 422 from the provider.
  case rejected(status: Int, detail: String)
  case unauthorized
  case payloadTooLarge
  case unsupportedMediaType
  case rateLimited(retryAfter: Double?)
  /// 529 / 5xx: try again later.
  case overloaded(status: Int)
  case http(status: Int, detail: String)
  case badResponse(String)
  /// The model declined the request (Claude `stop_reason: refusal`); the detail is the category.
  case refused(String)
  case transport(String)

  public var isRetryable: Bool {
    switch self {
    case .rateLimited, .overloaded, .transport: true
    default: false
    }
  }

  public var description: String {
    switch self {
    case .missingAPIKey(let name): "API key missing: \(name)"
    case .misconfigured(let s): "misconfigured: \(s)"
    case .invalidRequest(let s): "invalid request: \(s)"
    case .rejected(let status, let detail): "rejected (\(status)): \(detail)"
    case .unauthorized: "unauthorized (check the API key)"
    case .payloadTooLarge: "payload too large"
    case .unsupportedMediaType: "unsupported media type"
    case .rateLimited(let after): "rate limited\(after.map { ", retry after \($0) s" } ?? "")"
    case .overloaded(let status): "provider overloaded (\(status))"
    case .http(let status, let detail): "HTTP \(status): \(detail)"
    case .badResponse(let s): "unexpected response: \(s)"
    case .refused(let s): "the model declined: \(s)"
    case .transport(let s): "network: \(s)"
    }
  }

  /// Maps an HTTP status and body to an error (nil for 2xx).
  static func from(_ response: HTTPResponse) -> ProviderError? {
    let status = response.status
    guard !(200..<300).contains(status) else { return nil }
    let detail = Self.detail(from: response.body)
    switch status {
    case 400, 422: return .rejected(status: status, detail: detail)
    case 401, 403: return .unauthorized
    case 413: return .payloadTooLarge
    case 415: return .unsupportedMediaType
    case 429: return .rateLimited(retryAfter: response.header("retry-after").flatMap(Double.init))
    case 500...599: return .overloaded(status: status)
    default: return .http(status: status, detail: detail)
    }
  }

  /// A short readable detail from a JSON error body (`detail`, `error.message`, `message`).
  static func detail(from body: Data) -> String {
    let fallback = String(decoding: body.prefix(300), as: UTF8.self)
    guard let json = try? JSONSerialization.jsonObject(with: body) else { return fallback }
    if let dict = json as? [String: Any] {
      if let detail = dict["detail"] as? String { return detail }
      if let detail = dict["detail"] as? [[String: Any]] {
        return detail.map { item in
          let loc = (item["loc"] as? [Any])?.map { "\($0)" }.joined(separator: ".") ?? ""
          return "\(loc): \(item["msg"] as? String ?? "?")"
        }.joined(separator: "; ")
      }
      if let error = dict["error"] as? [String: Any], let message = error["message"] as? String { return message }
      if let message = dict["message"] as? String { return message }
    }
    return fallback
  }
}

/// Retries retryable provider errors with exponential backoff.
func withRetries<T: Sendable>(
  _ attempts: Int, baseDelay: Double = 0.5, sleep: @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
  _ body: () async throws -> T
) async throws -> T {
  var attempt = 0
  while true {
    do {
      return try await body()
    } catch let error as ProviderError where error.isRetryable && attempt < attempts {
      var delay = baseDelay * pow(2, Double(attempt))
      if case .rateLimited(let after?) = error { delay = max(delay, after) }
      attempt += 1
      try Task.checkCancellation()
      try await sleep(min(delay, 10))
    }
  }
}

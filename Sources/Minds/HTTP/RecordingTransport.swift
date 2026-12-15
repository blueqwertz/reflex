import Foundation

/// Passes requests through and writes each exchange to a directory as
/// `NN-request.json` / `NN-response.json` (bodies only; the request's headers are stored
/// redacted in `NN-request-headers.json`). For re-recording fixtures with `reflex-smoke --record`.
/// Multipart bodies are stored as they are; base64 image data is cut to keep files small.
public actor RecordingTransport: HTTPTransport {
  private let inner: any HTTPTransport
  private let directory: URL
  private var counter = 0

  public init(_ inner: any HTTPTransport, directory: URL) {
    self.inner = inner
    self.directory = directory
  }

  public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    counter += 1
    let stem = String(format: "%02d", counter)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Self.shorten(request.body).write(to: directory.appendingPathComponent("\(stem)-request.json"))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(request.redactedHeaders).write(to: directory.appendingPathComponent("\(stem)-request-headers.json"))
    let response = try await inner.send(request)
    try response.body.write(to: directory.appendingPathComponent("\(stem)-response.json"))
    return response
  }

  /// Replaces long base64 strings (`data_base64`, `data`) in a JSON body with a marker.
  static func shorten(_ body: Data) -> Data {
    guard var value = try? JSONDecoder().decode(JSONValue.self, from: body) else { return body }
    value = cut(value)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(value)) ?? body
  }

  private static func cut(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(let o):
      var copy: [String: JSONValue] = [:]
      for (k, v) in o {
        if (k == "data_base64" || k == "data"), case .string(let s) = v, s.count > 256 {
          copy[k] = .string("<\(s.count) base64 chars>")
        } else {
          copy[k] = cut(v)
        }
      }
      return .object(copy)
    case .array(let a): return .array(a.map(cut))
    default: return value
    }
  }
}

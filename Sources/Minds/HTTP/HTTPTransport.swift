import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A bare HTTP request, independent of URLSession so tests can record and replay exchanges.
public struct HTTPRequest: Sendable, Equatable {
  public var url: URL
  public var method: String
  public var headers: [String: String]
  public var body: Data
  public var timeout: TimeInterval

  public init(url: URL, method: String = "POST", headers: [String: String] = [:], body: Data = Data(), timeout: TimeInterval = 30) {
    self.url = url
    self.method = method
    self.headers = headers
    self.body = body
    self.timeout = timeout
  }

  /// Headers with secrets masked, for logs and errors.
  public var redactedHeaders: [String: String] {
    headers.reduce(into: [:]) { result, entry in
        let key = entry.key.lowercased()
        result[entry.key] = (key == "authorization" || key == "x-api-key") ? "<redacted>" : entry.value
      }
  }
}

public struct HTTPResponse: Sendable, Equatable {
  public var status: Int
  public var headers: [String: String]
  public var body: Data

  public init(status: Int, headers: [String: String] = [:], body: Data) {
    self.status = status
    self.headers = headers
    self.body = body
  }

  public func header(_ name: String) -> String? {
    headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
  }
}

public protocol HTTPTransport: Sendable {
  func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// URLSession-backed transport (macOS and Linux).
public struct URLSessionTransport: HTTPTransport {
  private let session: URLSession

  public init(session: URLSession = .shared) {
    self.session = session
  }

  public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeout)
    urlRequest.httpMethod = request.method
    for (key, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: key) }
    urlRequest.httpBody = request.body
    let session = self.session
    // dataTask + continuation works on both Darwin and swift-corelibs-foundation. Cancelling the
    // Swift task cancels the request at once (Stop must not wait for a model to answer).
    let box = DataTaskBox()
    let (data, response): (Data, URLResponse) = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let task = session.dataTask(with: urlRequest) { data, response, error in
          if let error {
            continuation.resume(throwing: error)
          } else if let response {
            continuation.resume(returning: (data ?? Data(), response))
          } else {
            continuation.resume(throwing: URLError(.badServerResponse))
          }
        }
        box.set(task)
        task.resume()
      }
    } onCancel: {
      box.cancel()
    }
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    var headers: [String: String] = [:]
    for (key, value) in http.allHeaderFields {
      if let key = key as? String { headers[key] = "\(value)" }
    }
    return HTTPResponse(status: http.statusCode, headers: headers, body: data)
  }
}

/// The running data task, so a cancellation that arrives before or after it starts cancels it.
private final class DataTaskBox: @unchecked Sendable {
  private let lock = NSLock()
  private var task: URLSessionDataTask?
  private var cancelled = false

  func set(_ task: URLSessionDataTask) {
    lock.lock()
    self.task = task
    let cancel = cancelled
    lock.unlock()
    if cancel { task.cancel() }
  }

  func cancel() {
    lock.lock()
    cancelled = true
    let task = self.task
    lock.unlock()
    task?.cancel()
  }
}

import Foundation
import Minds

/// Replays queued responses and records the requests.
actor FakeTransport: HTTPTransport {
  private(set) var requests: [HTTPRequest] = []
  private var responses: [Result<HTTPResponse, any Error>]

  init(_ responses: [Result<HTTPResponse, any Error>]) {
    self.responses = responses
  }

  init(status: Int = 200, body: Data, headers: [String: String] = [:]) {
    responses = [.success(HTTPResponse(status: status, headers: headers, body: body))]
  }

  func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    requests.append(request)
    guard !responses.isEmpty else { throw URLError(.cannotConnectToHost) }
    return try responses.removeFirst().get()
  }
}

func fixture(_ path: String) throws -> Data {
  guard let url = Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: nil) else {
    throw CocoaError(.fileNoSuchFile)
  }
  return try Data(contentsOf: url)
}

func json(_ data: Data) throws -> NSDictionary {
  try JSONSerialization.jsonObject(with: data) as! NSDictionary
}

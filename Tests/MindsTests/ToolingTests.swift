import Foundation
import ReflexCore
import Testing

@testable import Minds

@Suite struct ToolingTests {
  @Test func cliArguments() throws {
    let args = try CLIArguments(["claude", "--record", "out", "--difficult", "--limit=3", "x"], valued: ["record", "limit"])
    #expect(args.positionals == ["claude", "x"])
    #expect(args["record"] == "out" && args["limit"] == "3")
    #expect(args.has("difficult"))
    #expect(throws: CLIError("--record needs a value")) { try CLIArguments(["--record"], valued: ["record"]) }
  }

  @Test func recordingTransportRedactsAndShortens() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reflex-rec-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let inner = FakeTransport(body: Data(#"{"ok":true}"#.utf8))
    let recorder = RecordingTransport(inner, directory: dir)
    let big = String(repeating: "A", count: 1000)
    let body = Data(#"{"assets":{"screen":{"data_base64":"\#(big)"}},"state":"s"}"#.utf8)
    _ = try await recorder.send(HTTPRequest(url: URL(string: "https://example.invalid")!, headers: ["x-api-key": "test-key"], body: body))
    let request = try String(contentsOf: dir.appendingPathComponent("01-request.json"), encoding: .utf8)
    #expect(request.contains("<1000 base64 chars>"))
    #expect(!request.contains(big))
    let headers = try String(contentsOf: dir.appendingPathComponent("01-request-headers.json"), encoding: .utf8)
    #expect(headers.contains("<redacted>") && !headers.contains("test-key"))
    #expect(try Data(contentsOf: dir.appendingPathComponent("01-response.json")) == Data(#"{"ok":true}"#.utf8))
  }
}

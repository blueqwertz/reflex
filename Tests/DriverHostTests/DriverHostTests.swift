import AIComputerDriverKit
import Foundation
import Testing

@testable import DriverHost

/// The fake driver built next to the test bundle (`.build/<config>/FakeReflexDriver`).
func fakeDriver() throws -> URL {
  var dir = Bundle.main.bundleURL
  for _ in 0..<4 {
    let candidate = dir.appendingPathComponent("FakeReflexDriver")
    if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
    dir.deleteLastPathComponent()
  }
  // swift-testing on Linux runs from the build directory.
  let fromCwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent(".build/debug/FakeReflexDriver")
  if FileManager.default.isExecutableFile(atPath: fromCwd.path) { return fromCwd }
  throw CocoaError(.fileNoSuchFile)
}

func tempLog() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("reflex-driver-test-\(UUID().uuidString).log")
}

let target = DriverTarget(pid: 42, windowId: 7)

@Suite struct FrameCodecTests {
  @Test func roundTripsFramesSplitAcrossChunks() throws {
    let hello = DriverHello(protocolVersion: 2, generation: 1, capabilities: [])
    let body = try JSONEncoder().encode(DriverOutgoing.event(.ready(hello)))
    var length = UInt32(body.count).bigEndian
    var frame = Data(bytes: &length, count: 4)
    frame.append(body)
    let doubled = frame + frame
    var decoder = DriverFrameCodec.Decoder()
    var out: [DriverOutgoing] = []
    for i in stride(from: 0, to: doubled.count, by: 7) {
      out += try decoder.append(doubled[i..<min(i + 7, doubled.count)])
    }
    #expect(out == [.event(.ready(hello)), .event(.ready(hello))])
  }

  @Test func rejectsZeroLength() {
    var decoder = DriverFrameCodec.Decoder()
    #expect(throws: DriverFrameCodec.Failure.length(0)) { try decoder.append(Data([0, 0, 0, 0])) }
  }

  @Test func encodesBigEndianPrefix() throws {
    let data = try DriverFrameCodec.encode(DriverRequestFrame(id: 1, request: .hello(DriverHelloRequest())))
    let length = data.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    #expect(length == data.count - 4)
    let decoded = try JSONDecoder().decode(DriverRequestFrame.self, from: data.dropFirst(4))
    #expect(decoded.id == 1)
  }

  @Test func primitiveWireShapeMatchesSpec() throws {
    let json = try JSONEncoder().encode(DriverPrimitive.axMenu(path: ["Ablage", "Neu"]))
    let object = try JSONSerialization.jsonObject(with: json) as! [String: Any]
    #expect(object["op"] as? String == "axMenu")
    #expect(object["path"] as? [String] == ["Ablage", "Neu"])
  }
}

@Suite(.serialized) struct DriverClientTests {
  @Test func startsAndAnswersRequests() async throws {
    let client = DriverClient { _ in }
    let hello = try await client.start(
      DriverLaunch(executable: try fakeDriver(), log: tempLog(), generation: 5), timeout: .seconds(5))
    #expect(hello.generation == 5)
    #expect(hello.protocolVersion == driverProtocolVersion)
    let result = await client.send(.snapshot(DriverSnapshotRequest(target: target)), timeout: .seconds(5))
    guard case .success(.snapshot(let snap)) = result else {
      Issue.record("unexpected \(result)")
      return
    }
    #expect(snap.snapshotId == "s1")
    #expect(snap.elements.count == 2)
    await client.stop()
  }

  @Test func silentDriverFailsToStart() async throws {
    let client = DriverClient { _ in }
    await #expect(throws: DriverClientFailure.self) {
      try await client.start(
        DriverLaunch(executable: try fakeDriver(), log: tempLog(), generation: 1, extraEnvironment: ["FAKE_DRIVER_MODE": "silent"]),
        timeout: .milliseconds(500))
    }
  }

  @Test func crashMidPerformReportsExited() async throws {
    let exits = ExitRecorder()
    let client = DriverClient { generation in exits.record(generation) }
    _ = try await client.start(
      DriverLaunch(executable: try fakeDriver(), log: tempLog(), generation: 3, extraEnvironment: ["FAKE_DRIVER_MODE": "crash"]),
      timeout: .seconds(5))
    let result = await client.send(
      .perform(DriverPerformRequest(target: target, primitive: .keys(chord: "cmd+n"), routeAllow: [], deadlineMilliseconds: 1000)),
      timeout: .seconds(5))
    #expect(result == .failure(.exited))
    try await Task.sleep(for: .milliseconds(200))
    #expect(exits.values == [3])
    #expect(await client.processIdentifier == nil)
  }

  @Test func slowReadTimesOut() async throws {
    let client = DriverClient { _ in }
    _ = try await client.start(
      DriverLaunch(executable: try fakeDriver(), log: tempLog(), generation: 1, extraEnvironment: ["FAKE_DRIVER_MODE": "slow"]),
      timeout: .seconds(5))
    let result = await client.send(.probe(DriverProbeRequest(target: target)), timeout: .milliseconds(300))
    #expect(result == .failure(.timedOut))
    await client.stop()
  }

  @Test func refusalIsReported() async throws {
    let client = DriverClient { _ in }
    _ = try await client.start(DriverLaunch(executable: try fakeDriver(), log: tempLog(), generation: 1), timeout: .seconds(5))
    let result = await client.send(.capture(DriverCaptureRequest(target: target)), timeout: .seconds(5))
    guard case .failure(.refused(let failure)) = result else {
      Issue.record("unexpected \(result)")
      return
    }
    #expect(failure.code == .capabilityUnavailable)
    await client.stop()
  }

  @Test func malformedFrameKillsDriver() async throws {
    let client = DriverClient { _ in }
    _ = try await client.start(
      DriverLaunch(executable: try fakeDriver(), log: tempLog(), generation: 1, extraEnvironment: ["FAKE_DRIVER_MODE": "garbage"]),
      timeout: .seconds(5))
    let result = await client.send(.probe(DriverProbeRequest(target: target)), timeout: .seconds(5))
    #expect(result == .failure(.exited))
  }
}

@Suite(.serialized) struct DriverServiceTests {
  @Test func restartsAfterCrash() async throws {
    let service = DriverService(
      executable: try fakeDriver(), logFile: tempLog(), extraEnvironment: ["FAKE_DRIVER_MODE": "crash"])
    let first = try await service.ensureRunning()
    #expect(first.generation == 1)
    await #expect(throws: DriverClientFailure.exited) {
      try await service.perform(target, .keys(chord: "return"))
    }
    try await Task.sleep(for: .milliseconds(300))
    let second = try await service.ensureRunning()
    #expect(second.generation == 2)
    await service.stop()
  }

  @Test func staleTokenIsRefused() async throws {
    let service = DriverService(executable: try fakeDriver(), logFile: tempLog())
    let snap = try await service.snapshot(target)
    _ = try await service.perform(target, .axAction(element: "\(snap.snapshotId).e1", action: .press))
    _ = try await service.snapshot(target)
    await #expect(throws: DriverClientFailure.self) {
      try await service.perform(target, .axAction(element: "\(snap.snapshotId).e1", action: .press))
    }
    await service.stop()
  }
}

final class ExitRecorder: @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Int] = []
  func record(_ g: Int) { lock.withLock { recorded.append(g) } }
  var values: [Int] { lock.withLock { recorded } }
}

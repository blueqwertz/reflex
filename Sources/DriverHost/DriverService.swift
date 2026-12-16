import AIComputerDriverKit
import Foundation
import ReflexCore

/// The app-facing driver connection: starts `reflex-driver` lazily, starts a new generation after
/// a crash (§8.11), logs its capabilities, and offers typed calls with sensible timeouts.
public actor DriverService {
  public struct Timeouts: Sendable {
    public var start: Duration = .seconds(5)
    public var read: Duration = .seconds(4)
    /// The perform deadline the driver enforces itself; the host waits a little longer.
    public var performDeadline: Duration = .seconds(5)
    public var capture: Duration = .seconds(5)
    public init() {}
  }

  private let executable: URL
  private let logFile: URL
  private let timeouts: Timeouts
  private let extraEnvironment: [String: String]
  private var client: DriverClient?
  private var generation = 0
  public private(set) var hello: DriverHello?
  private let log = ReflexLog.logger("driver")

  public init(
    executable: URL, logFile: URL, timeouts: Timeouts = Timeouts(), extraEnvironment: [String: String] = [:]
  ) {
    self.executable = executable
    self.logFile = logFile
    self.timeouts = timeouts
    self.extraEnvironment = extraEnvironment
  }

  /// Starts the driver if none runs. Returns its `hello` (capabilities).
  @discardableResult
  public func ensureRunning() async throws(DriverClientFailure) -> DriverHello {
    if let client, await client.processIdentifier != nil, let hello { return hello }
    generation += 1
    let owner = generation
    let client = DriverClient { [weak self] exited in
      Task { await self?.driverExited(exited, owner: owner) }
    }
    self.client = client
    let hello = try await client.start(
      DriverLaunch(executable: executable, log: logFile, generation: owner, extraEnvironment: extraEnvironment),
      timeout: timeouts.start)
    guard hello.protocolVersion == driverProtocolVersion else {
      await client.stop()
      throw .launch("driver speaks protocol \(hello.protocolVersion), host \(driverProtocolVersion)")
    }
    self.hello = hello
    let caps = hello.capabilities.map { "\($0.name)=\($0.available ? "yes" : "no")" }.joined(separator: " ")
    log.notice("driver generation \(owner) ready, attributed to \(hello.attributedBundleId ?? "-"): \(caps)")
    return hello
  }

  private func driverExited(_ exited: Int, owner: Int) {
    guard owner == generation else { return }
    log.error("driver generation \(exited) exited; the next request starts a new one")
    hello = nil
    client = nil
  }

  public func stop() async {
    await client?.stop()
    client = nil
    hello = nil
  }

  private func send(_ request: DriverRequest, timeout: Duration) async throws(DriverClientFailure) -> DriverResult {
    try await ensureRunning()
    guard let client else { throw .notRunning }
    switch await client.send(request, timeout: timeout) {
    case .success(let result): return result
    case .failure(let failure): throw failure
    }
  }

  public func probe(_ target: DriverTarget) async throws(DriverClientFailure) -> DriverProbeResult {
    guard case .probe(let r) = try await send(.probe(DriverProbeRequest(target: target)), timeout: timeouts.read) else {
      throw .malformed("expected probe")
    }
    return r
  }

  public func prepare(_ target: DriverTarget, webAccessibility: Bool, keepAlive: Bool, skipWebTreeWait: Bool? = nil) async throws(DriverClientFailure) -> DriverPrepareResult {
    guard case .prepare(let r) = try await send(
      .prepare(DriverPrepareRequest(target: target, enableWebAccessibility: webAccessibility, occlusionKeepAlive: keepAlive,
        skipWebTreeWait: skipWebTreeWait)),
      timeout: timeouts.read)
    else { throw .malformed("expected prepare") }
    return r
  }

  public func snapshot(_ target: DriverTarget, maxElements: Int? = nil) async throws(DriverClientFailure) -> DriverSnapshotResult {
    guard case .snapshot(let r) = try await send(
      .snapshot(DriverSnapshotRequest(target: target, maxElements: maxElements)), timeout: timeouts.read)
    else { throw .malformed("expected snapshot") }
    return r
  }

  public func perform(
    _ target: DriverTarget, _ primitive: DriverPrimitive, routeAllow: [DriverRoute] = []
  ) async throws(DriverClientFailure) -> DriverReceipt {
    let deadline = timeouts.performDeadline
    let ms = Double(deadline.components.seconds) * 1000 + Double(deadline.components.attoseconds) / 1e15
    let request = DriverPerformRequest(target: target, primitive: primitive, routeAllow: routeAllow, deadlineMilliseconds: ms)
    guard case .perform(let r) = try await send(.perform(request), timeout: deadline + .seconds(2)) else {
      throw .malformed("expected perform")
    }
    return r.receipt
  }

  public func capture(_ target: DriverTarget, maxLongEdge: Int?) async throws(DriverClientFailure) -> DriverCaptureResult {
    guard case .capture(let r) = try await send(
      .capture(DriverCaptureRequest(target: target, maxLongEdge: maxLongEdge)), timeout: timeouts.capture)
    else { throw .malformed("expected capture") }
    return r
  }
}

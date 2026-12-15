// A stand-in for `reflex-driver` that speaks the same length-prefixed protocol, for DriverHost
// tests on any platform. Behaviour is chosen by the FAKE_DRIVER_MODE environment variable:
//   normal  – answers hello/probe/snapshot/perform/cancel
//   silent  – never sends `ready`
//   crash   – exits on the first perform without answering
//   slow    – delays every response by 2 s
//   garbage – answers the first request with a corrupt frame
import AIComputerDriverKit
import Foundation

let mode = ProcessInfo.processInfo.environment["FAKE_DRIVER_MODE"] ?? "normal"
let generation = Int(ProcessInfo.processInfo.environment["AI_COMPUTER_DRIVER_GENERATION"] ?? "1") ?? 1
let stdout = FileHandle.standardOutput
let stdin = FileHandle.standardInput
let encoder = JSONEncoder()

func write(_ outgoing: DriverOutgoing) {
  let body = try! encoder.encode(outgoing)
  var length = UInt32(body.count).bigEndian
  var data = Data(bytes: &length, count: 4)
  data.append(body)
  stdout.write(data)
}

func readExactly(_ n: Int) -> Data? {
  var data = Data()
  while data.count < n {
    let chunk = stdin.readData(ofLength: n - data.count)
    if chunk.isEmpty { return nil }
    data.append(chunk)
  }
  return data
}

let hello = DriverHello(
  protocolVersion: driverProtocolVersion, generation: generation, attributedBundleId: "at.reflex.fake",
  capabilities: [DriverCapability(name: DriverCapabilityName.accessibility, available: true)])
if mode != "silent" { write(.event(.ready(hello))) }

var snapshotCounter = 0
var answered = 0
while let header = readExactly(4) {
  let length = header.reduce(0) { $0 << 8 | Int($1) }
  guard let body = readExactly(length),
    let frame = try? JSONDecoder().decode(DriverRequestFrame.self, from: body)
  else { exit(2) }
  if mode == "slow" { Thread.sleep(forTimeInterval: 2) }
  if mode == "garbage" && answered == 0 {
    var bad = UInt32(5).bigEndian
    var data = Data(bytes: &bad, count: 4)
    data.append(Data("nope!".utf8))
    stdout.write(data)
    answered += 1
    continue
  }
  answered += 1
  let result: DriverResult
  switch frame.request {
  case .hello: result = .hello(hello)
  case .probe:
    result = .probe(DriverProbeResult(toolkit: .appKit, placement: DriverWindowPlacement(minimized: false, onActiveSpace: true, fullScreen: false), routes: [.axAction]))
  case .snapshot(let r):
    snapshotCounter += 1
    result = .snapshot(
      DriverSnapshotResult(
        snapshotId: "s\(snapshotCounter)", target: r.target, windowTitle: "Fake",
        elements: [
          DriverElement(index: 0, role: "AXWindow", label: "Fake"),
          DriverElement(index: 1, parentIndex: 0, role: "AXButton", label: "OK", enabled: true,
                        frame: DriverRect(x: 10, y: 20, width: 80, height: 24), actions: ["AXPress"]),
        ]))
  case .perform(let r):
    if mode == "crash" { exit(3) }
    if case .axAction(let element, _) = r.primitive, !element.hasPrefix("s\(snapshotCounter).") {
      write(.response(DriverResponseFrame(id: frame.id, failure: DriverFailure(code: .staleElement, message: element))))
      continue
    }
    result = .perform(DriverPerformResult(receipt: DriverReceipt(route: .axAction, dispatched: true)))
  case .cancel: result = .cancel(DriverAck())
  case .release: result = .release(DriverAck())
  case .prepare: result = .prepare(DriverPrepareResult(webAccessibility: nil, occlusionKeepAlive: nil))
  case .capture:
    write(.response(DriverResponseFrame(id: frame.id, failure: DriverFailure(code: .capabilityUnavailable))))
    continue
  }
  write(.response(DriverResponseFrame(id: frame.id, result: result)))
}

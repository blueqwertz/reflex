// reflex-driverctl: a tiny debug CLI for the vendored driver (Vendor/AtdDriver, `reflex-driver`).
// Starts the driver, waits for its `ready` event, then sends probe / snapshot / perform and prints
// the result. Synchronous on purpose: it is a test tool, not the app's DriverHost.
//
//   reflex-driverctl [--driver <path>] hello
//   reflex-driverctl [--driver <path>] probe     --app <name|bundleId|pid>
//   reflex-driverctl [--driver <path>] snapshot  --app <…> [--all] [--max 600] [--json]
//   reflex-driverctl [--driver <path>] perform   --app <…> [--max 2000] --press <index>
//                                                 --type <text> [--element <index>]
//                                                 --set-value <index> <text>
//                                                 --menu "Ablage>Neu"
//                                                 --keys "cmd+n"
//                                                 --focus <index>
//
// Element indices refer to the snapshot `perform` takes right before acting (same app state as
// the `snapshot` you looked at, unless the UI changed in between).
//
// The terminal running this needs the Accessibility permission (the driver inherits it).
#if os(macOS)
import AIComputerDriverKit
import AppKit
import DriverHost
import Foundation

struct CtlError: Error, CustomStringConvertible { let description: String }

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("reflex-driverctl: \(message)\n".utf8))
  exit(1)
}

// MARK: Arguments

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func take(_ flag: String) -> String? {
  guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
  let value = args[i + 1]
  args.removeSubrange(i...(i + 1))
  return value
}
@MainActor func takeFlag(_ flag: String) -> Bool {
  guard let i = args.firstIndex(of: flag) else { return false }
  args.remove(at: i)
  return true
}

let driverPathArg = take("--driver")
guard !args.isEmpty else {
  print(
    """
    usage: reflex-driverctl [--driver <path>] hello|probe|snapshot|perform [options]
      probe     --app <name|bundleId|pid>
      snapshot  --app <…> [--all] [--max N] [--json]
      perform   --app <…> (--press I | --type TEXT [--element I] | --set-value I TEXT
                           | --menu "Ablage>Neu" | --keys cmd+n | --focus I)
    """)
  exit(2)
}
let command = args.removeFirst()

@MainActor func locateDriver() -> URL {
  if let driverPathArg { return URL(fileURLWithPath: driverPathArg) }
  let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
  let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  let candidates = [
    me.deletingLastPathComponent().appendingPathComponent("reflex-driver"),
    cwd.appendingPathComponent("Vendor/AtdDriver/.build/release/reflex-driver"),
    cwd.appendingPathComponent("Vendor/AtdDriver/.build/debug/reflex-driver"),
    cwd.appendingPathComponent(".build/release/reflex-driver"),
    cwd.appendingPathComponent(".build/debug/reflex-driver"),
  ]
  for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate.path) {
    return candidate
  }
  fail("reflex-driver not found; build it (swift build -c release --package-path Vendor/AtdDriver) or pass --driver")
}

// MARK: Synchronous driver connection

final class SyncDriver {
  let process = Process()
  let toDriver = Pipe()
  let fromDriver = Pipe()
  var decoder = DriverFrameCodec.Decoder()
  var queued: [DriverOutgoing] = []
  var nextId = 0

  init(executable: URL) throws {
    process.executableURL = executable
    process.standardInput = toDriver
    process.standardOutput = fromDriver
    process.standardError = FileHandle.standardError
    var env = ProcessInfo.processInfo.environment
    env["AI_COMPUTER_DRIVER_GENERATION"] = "1"
    process.environment = env
    try process.run()
  }

  func nextOutgoing() throws -> DriverOutgoing {
    while queued.isEmpty {
      let chunk = fromDriver.fileHandleForReading.availableData
      if chunk.isEmpty { throw CtlError(description: "driver exited (stdout closed)") }
      queued += try decoder.append(chunk)
    }
    return queued.removeFirst()
  }

  func waitReady() throws -> DriverHello {
    while true {
      if case .event(.ready(let hello)) = try nextOutgoing() { return hello }
    }
  }

  func send(_ request: DriverRequest) throws -> DriverResult {
    nextId += 1
    let id = nextId
    let frame = try DriverFrameCodec.encode(DriverRequestFrame(id: id, request: request))
    toDriver.fileHandleForWriting.write(frame)
    while true {
      guard case .response(let response) = try nextOutgoing(), response.id == id else { continue }
      if let failure = response.failure {
        throw CtlError(
          description:
            "driver refused: \(failure.code.rawValue) \(failure.message ?? "")"
            + (failure.mayHaveDispatched ? " (may have dispatched)" : ""))
      }
      guard let result = response.result else { throw CtlError(description: "empty response") }
      return result
    }
  }

  func close() {
    try? toDriver.fileHandleForWriting.close()
    process.waitUntilExit()
  }
}

// MARK: Output helpers

func pad(_ s: String, _ n: Int) -> String {
  s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count)
}

func printTable(_ snapshot: DriverSnapshotResult, all: Bool) {
  print("snapshot \(snapshot.snapshotId)  window \"\(snapshot.windowTitle ?? "")\"  elements \(snapshot.elements.count)"
    + (snapshot.truncated ? " (truncated)" : "")
    + (snapshot.degradedReason.map { "  degraded: \($0)" } ?? ""))
  print(pad("idx", 5) + pad("role", 22) + pad("label", 32) + pad("value", 22) + pad("frame", 24) + "actions")
  for e in snapshot.elements {
    let interesting = !e.actions.isEmpty || e.label != nil || e.value != nil
    if !all && !interesting { continue }
    let role = e.role + (e.subrole.map { "/\($0)" } ?? "")
    let frame = e.frame.map { "\(Int($0.x)),\(Int($0.y)) \(Int($0.width))x\(Int($0.height))" } ?? "-"
    let flags = (e.enabled == false ? " disabled" : "") + (e.focused == true ? " focused" : "")
    print(
      pad(String(e.index), 5) + pad(role, 22) + pad(e.label ?? "", 32) + pad(e.value ?? "", 22)
        + pad(frame, 24) + e.actions.joined(separator: ",") + flags)
  }
}

func json<T: Encodable>(_ value: T) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
  return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
}

// MARK: Main

/// Some apps report AXFocused on many elements (Notes: every sidebar cell). Prefer a focused
/// text role; fall back to nil (window-routed text) instead of typing into a cell.
func focusedTextElement(in snap: DriverSnapshotResult) -> DriverElement? {
  let textRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField", "AXWebArea"]
  return snap.elements.last(where: { $0.focused == true && textRoles.contains($0.role) })
}

@MainActor
func resolveTarget() -> DriverTarget {
  guard let query = take("--app") else { fail("--app <name|bundleId|pid> is required") }
  guard let app = WindowLocator.app(matching: query) else { fail("no running app matches '\(query)'") }
  guard let window = WindowLocator.mainWindow(pid: app.pid) else {
    fail("\(app.name ?? query) (pid \(app.pid)) has no window")
  }
  print("target: \(app.name ?? "?") [\(app.bundleId ?? "-")] pid \(app.pid), window \(window.windowId) \"\(window.title ?? "")\"")
  return DriverTarget(pid: app.pid, windowId: window.windowId)
}

@MainActor
func run() throws {
  let driver = try SyncDriver(executable: locateDriver())
  defer { driver.close() }
  let hello = try driver.waitReady()
  switch command {
  case "hello":
    print(json(hello))
  case "probe":
    let target = resolveTarget()
    guard case .probe(let probe) = try driver.send(.probe(DriverProbeRequest(target: target))) else {
      throw CtlError(description: "unexpected result")
    }
    print("capabilities:")
    for c in hello.capabilities { print("  \(c.available ? "✓" : "✗") \(c.name)\(c.detail.map { " (\($0))" } ?? "")") }
    print(json(probe))
  case "snapshot":
    let target = resolveTarget()
    let all = takeFlag("--all")
    let asJSON = takeFlag("--json")
    let max = take("--max").flatMap(Int.init)
    let start = Date()
    guard case .snapshot(let snap) = try driver.send(
      .snapshot(DriverSnapshotRequest(target: target, maxElements: max)))
    else { throw CtlError(description: "unexpected result") }
    if asJSON { print(json(snap)) } else { printTable(snap, all: all) }
    print(String(format: "snapshot took %.0f ms", Date().timeIntervalSince(start) * 1000))
  case "perform":
    let target = resolveTarget()
    // Toolbars come last in the AX walk (Notes: index ~830), so the driver default of 600 cuts
    // them off. Act on a larger snapshot unless --max says otherwise.
    let max = take("--max").flatMap(Int.init) ?? 2000
    guard case .snapshot(let snap) = try driver.send(
      .snapshot(DriverSnapshotRequest(target: target, maxElements: max)))
    else { throw CtlError(description: "unexpected result") }
    func token(_ index: String) -> String {
      guard let i = Int(index), snap.elements.contains(where: { $0.index == i }) else {
        fail("no element \(index) in snapshot \(snap.snapshotId)")
      }
      return "\(snap.snapshotId).e\(i)"
    }
    let primitive: DriverPrimitive
    if let index = take("--press") {
      primitive = .axAction(element: token(index), action: .press)
    } else if let index = take("--focus") {
      primitive = .axFocus(element: token(index))
    } else if let index = take("--set-value") {
      guard !args.isEmpty else { fail("--set-value <index> <text>") }
      primitive = .axSetValue(element: token(index), value: args.removeFirst())
    } else if let text = take("--type") {
      if let index = take("--element") {
        primitive = .axInsertText(element: token(index), text: text, replaceRange: nil)
      } else if let focused = focusedTextElement(in: snap) {
        print("typing into focused element \(focused.index) (\(focused.role))")
        primitive = .axInsertText(element: token(String(focused.index)), text: text, replaceRange: nil)
      } else {
        print("no focused element; sending window-routed text")
        primitive = .text(text: text)
      }
    } else if let path = take("--menu") {
      primitive = .axMenu(path: path.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) })
    } else if let chord = take("--keys") {
      primitive = .keys(chord: chord)
    } else {
      fail("perform needs --press, --type, --set-value, --menu, --keys or --focus")
    }
    let request = DriverPerformRequest(
      target: target, primitive: primitive, routeAllow: [], deadlineMilliseconds: 5000)
    guard case .perform(let result) = try driver.send(.perform(request)) else {
      throw CtlError(description: "unexpected result")
    }
    print(json(result.receipt))
  default:
    fail("unknown command \(command)")
  }
}

do {
  try run()
} catch {
  fail(String(describing: error))
}
#else
print("reflex-driverctl only runs on macOS.")
#endif

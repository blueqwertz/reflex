#if canImport(AppKit)
import Foundation
import ReflexCore

/// `ShellRunning` on this Mac: `/bin/zsh -c` in a child process with its own process group, in
/// the given folder. Standard output and error are read together; long output is shortened in
/// the middle. Cancelling the calling task or the timeout ends the whole process group at once.
public struct LocalShell: ShellRunning {
  /// Output beyond this many characters keeps its head and tail.
  public static let outputLimit = 12_000

  public init() {}

  public func run(_ command: String, directory: String, timeout: Duration) async throws -> ShellResult {
    try Task.checkCancellation()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = ["-c", command]
    process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
    var environment = ProcessInfo.processInfo.environment
    let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + path
    environment["LANG"] = environment["LANG"] ?? "de_AT.UTF-8"
    // No pager, no prompts waiting for input that never comes.
    environment["PAGER"] = "cat"
    environment["GIT_PAGER"] = "cat"
    environment["GIT_TERMINAL_PROMPT"] = "0"
    process.environment = environment
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    process.standardInput = FileHandle.nullDevice

    let collector = OutputCollector()
    pipe.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
      } else {
        collector.append(data)
      }
    }

    let box = ProcessBox(process)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ShellResult, Error>) in
        process.terminationHandler = { finished in
          pipe.fileHandleForReading.readabilityHandler = nil
          let rest = (try? pipe.fileHandleForReading.readToEnd()) ?? nil
          if let rest { collector.append(rest) }
          let result = ShellResult(
            exitCode: finished.terminationStatus, output: Self.shorten(collector.text), timedOut: box.timedOut)
          if box.cancelled {
            continuation.resume(throwing: CancellationError())
          } else {
            continuation.resume(returning: result)
          }
        }
        do {
          try process.run()
          // Own process group, so the timeout and Stop end the children too.
          setpgid(process.processIdentifier, process.processIdentifier)
        } catch {
          continuation.resume(throwing: error)
          return
        }
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
          guard process.isRunning else { return }
          box.timedOut = true
          box.terminate()
        }
      }
    } onCancel: {
      box.cancelled = true
      box.terminate()
    }
  }

  /// Head and tail of long output, with a marker in between.
  static func shorten(_ text: String, limit: Int = outputLimit) -> String {
    guard text.count > limit else { return text }
    let head = text.prefix(limit * 2 / 3)
    let tail = text.suffix(limit / 3)
    return "\(head)\n… (\(text.count - limit) characters left out) …\n\(tail)"
  }
}

/// Collects a child's output from the pipe's handler thread.
private final class OutputCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var data = Data()

  func append(_ chunk: Data) {
    lock.withLock { data.append(chunk) }
  }

  var text: String {
    lock.withLock { String(decoding: data, as: UTF8.self) }
  }
}

/// The running process, shared with the cancellation and timeout handlers.
private final class ProcessBox: @unchecked Sendable {
  private let process: Process
  private let lock = NSLock()
  private var _cancelled = false
  private var _timedOut = false

  init(_ process: Process) { self.process = process }

  var cancelled: Bool {
    get { lock.withLock { _cancelled } }
    set { lock.withLock { _cancelled = newValue } }
  }

  var timedOut: Bool {
    get { lock.withLock { _timedOut } }
    set { lock.withLock { _timedOut = newValue } }
  }

  /// SIGTERM to the group, SIGKILL half a second later if it is still there.
  func terminate() {
    guard process.isRunning else { return }
    let pid = process.processIdentifier
    kill(-pid, SIGTERM)
    process.terminate()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [process] in
      if process.isRunning { kill(-pid, SIGKILL) }
    }
  }
}
#endif

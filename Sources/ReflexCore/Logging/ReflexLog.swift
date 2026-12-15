import Foundation

#if canImport(os)
import os

/// Logging goes through `os.Logger`, subsystem `at.reflex`, one category per module.
/// Shared (cross-platform) code only uses plain string interpolation, so the same call sites
/// compile against the Linux fallback below. Dynamic values are therefore `<private>` in
/// Console.app unless a debugger is attached; secrets never reach a log line at all.
public typealias ReflexLogger = os.Logger

public enum ReflexLog {
  public static let subsystem = "at.reflex"

  public static func logger(_ category: String) -> ReflexLogger {
    os.Logger(subsystem: subsystem, category: category)
  }
}
#else
/// Linux fallback with the subset of `os.Logger`'s API the shared code uses. Writes to stderr.
public struct ReflexLogger: Sendable {
  public let category: String

  public func debug(_ message: String) { write("debug", message) }
  public func info(_ message: String) { write("info", message) }
  public func notice(_ message: String) { write("notice", message) }
  public func warning(_ message: String) { write("warning", message) }
  public func error(_ message: String) { write("error", message) }
  public func fault(_ message: String) { write("fault", message) }

  private func write(_ level: String, _ message: String) {
    guard ProcessInfo.processInfo.environment["REFLEX_LOG"] != nil || level != "debug" else { return }
    FileHandle.standardError.write(Data("[at.reflex:\(category)] \(level): \(message)\n".utf8))
  }
}

public enum ReflexLog {
  public static let subsystem = "at.reflex"

  public static func logger(_ category: String) -> ReflexLogger {
    ReflexLogger(category: category)
  }
}
#endif

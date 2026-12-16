import Foundation

/// Color of the status pill's dot (§7): orange = acting (System 1), violet = thinking
/// (System 2), yellow = waiting for the user, red = error, green = done, gray = stopped.
public enum StatusDot: String, Sendable, Equatable {
  case acting, composing, thinking, waiting, error, done, idle

  public init(_ status: AgentStatus) {
    switch status.phase {
    case .composing, .lookingUp: self = .composing
    case .planning, .repairing: self = .thinking
    case .acting, .checking: self = status.mind == .system2 ? .thinking : .acting
    case .confirming, .needsInput: self = .waiting
    case .failed: self = .error
    case .done: self = .done
    case .stopped: self = .idle
    }
  }

  /// The pill fades out by itself in these states (done after ~2 s, §7).
  public var fadesOut: Bool { self == .done || self == .idle }
}

import Foundation

/// One failed try at a step, as System 2 needs to see it before it repairs the step: what was
/// tried, where, why it stopped and the System 1 numbers (box confidence, grounding) at that time.
public struct FailedAttempt: Equatable, Sendable {
  public var stepId: String
  public var action: ActionKind
  public var target: String?
  public var reason: EscalationReason
  /// The System 1 answers at that moment, short ("box conf 0.22; grounding e12 0.41").
  public var evidence: String?

  public init(stepId: String, action: ActionKind, target: String?, reason: EscalationReason, evidence: String? = nil) {
    self.stepId = stepId
    self.action = action
    self.target = target
    self.reason = reason
    self.evidence = evidence
  }

  /// One readable line for the repair prompt.
  public var line: String {
    var text = "\(stepId): \(action.rawValue)"
    if let target, !target.isEmpty { text += " on \(target)" }
    text += " failed (\(reason.rawValue))"
    if let evidence, !evidence.isEmpty { text += ", \(evidence)" }
    return text
  }
}

public enum RepairCheck: Equatable, Sendable {
  case accept
  /// Rejected with feedback for System 2: what is wrong and what to do instead.
  case reject(String)
}

/// Stops repairs that repeat a failed try or contradict it. The repair is asked again once with
/// the reason; a second rejection ends the task instead of looping on the same step.
public enum RepairGuard {
  /// Rejected proposals allowed per escalation before the task stops.
  public static let maxRejections = 1

  /// Failures after which repeating the same action on the same target is futile: the element was
  /// found but did nothing, was unclear, or the screen did not show the result. A failure that
  /// System 1 only asked to escalate, or one that stopped before acting, may be retried.
  public static let futileReasons: Set<EscalationReason> = [
    .lowConfidence, .ambiguous, .noMatchingElement, .postconditionFailed,
  ]

  /// Judges the first replacement step of a patch against the failed tries on the current step.
  /// Only `patch` decisions carry steps; ask, done and abort are always accepted.
  public static func judge(_ patch: PlanPatch, currentStepId: String, failures: [FailedAttempt]) -> RepairCheck {
    guard patch.decision == .patch, let first = patch.steps?.first else { return .accept }
    let previous = failures.filter { $0.stepId == currentStepId }
    guard !previous.isEmpty else { return .accept }
    let newTarget = normalized(first.target?.description)
    let newKind = first.action.kind

    if let same = previous.first(where: {
      futileReasons.contains($0.reason) && $0.action == newKind && normalized($0.target) == newTarget
    }) {
      return .reject(
        "The proposed first step repeats a try that already failed: \(same.line). Choose another strategy: "
          + "a keyboard shortcut, a menu path, a different element, open_url, or ask the user.")
    }
    // Scrolling away from the target that was just clicked (or typed into) contradicts the failed
    // try; scrolling to reveal the target before clicking it is a different case and is allowed.
    if newKind == .scroll, let newTarget,
       previous.contains(where: { [.press, .type, .setValue].contains($0.action) && normalized($0.target) == newTarget }) {
      return .reject(
        "The proposed first step scrolls where the failed try pressed or typed on \(newTarget). "
          + "Do not contradict the failed action; choose a different way to reach the goal.")
    }
    return .accept
  }

  static func normalized(_ text: String?) -> String? {
    guard let text else { return nil }
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return value.isEmpty ? nil : value
  }
}

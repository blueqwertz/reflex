import Foundation

public enum EscalationReason: String, Codable, Sendable, Equatable {
  /// Grounding confidence under the threshold and no usable box.
  case lowConfidence
  /// Top-1 and top-2 candidates too close.
  case ambiguous
  /// The model said no listed element fits.
  case noMatchingElement
  case preconditionFailed
  case postconditionFailed
  case loadingTimedOut
  case anomaly
  /// System 1 chose `escalate` itself.
  case decisionRequested
  case actionFailed
  /// The step's effect is unknown (driver exited or timed out mid-action).
  case actionOutcomeUnknown
}

/// The rules of HANDOFF §6.4, pure and per-model configurable.
public struct EscalationPolicy: Sendable, Equatable {
  public var thresholds: EscalationThresholds

  public init(thresholds: EscalationThresholds) {
    self.thresholds = thresholds
  }

  public enum Grounding: Equatable, Sendable {
    case accept(String)
    /// Not good enough; try a box question, then escalate with the reason.
    case uncertain(EscalationReason)
  }

  /// Judges a grounding `choice` answer. `noneLabel` is the "no element fits" option.
  public func judgeGrounding(_ answer: Answer?, noneLabel: String) -> Grounding {
    guard case .choice(let choice, let confidence, _)? = answer else {
      return .uncertain(.lowConfidence)
    }
    if choice == noneLabel { return .uncertain(.noMatchingElement) }
    if confidence < thresholds.groundingConfidence { return .uncertain(.lowConfidence) }
    if let margin = answer?.choiceMargin, margin < thresholds.groundingMargin {
      return .uncertain(.ambiguous)
    }
    return .accept(choice)
  }

  /// Box confidence needed when System 1 said no listed element is the target: the box then
  /// looks for something the accessibility tree does not show, which is often not there yet.
  public static let unlistedBoxConfidence = 0.75

  /// A located box is usable when it is valid and confident enough (a missing confidence is not).
  /// `minimum` raises the configured threshold, never lowers it.
  public func acceptBox(_ answer: Answer?, minimum: Double = 0) -> NormalizedBox? {
    guard case .box(let box, let confidence)? = answer, box.isValid, box.left < box.right, box.top < box.bottom,
      let confidence, confidence >= max(thresholds.boxConfidence, minimum)
    else { return nil }
    return box
  }

  public func preconditionHolds(_ probability: Double?) -> Bool {
    guard let probability else { return true }
    return probability >= thresholds.precondition
  }

  /// Irreversible steps always need the user; otherwise when System 1 rates the risk high.
  public func needsConfirmation(planRisk: Risk, riskProbability: Double?) -> Bool {
    if planRisk == .irreversible { return true }
    return (riskProbability ?? 0) > thresholds.risk
  }

  public enum PostAction: Equatable, Sendable {
    case done
    case wait
    case retry
    case escalate(EscalationReason)
  }

  /// After the action: postcondition, anomaly and System 1's own `next` choice.
  /// `attempt` counts this step's attempts so far (1 = first), `waits` the uncertain checks already repeated.
  /// `retryable` is false for steps that must not simply be repeated (irreversible, typing).
  public func judgePostAction(
    postcondition: Double?, anomaly: Double?, next: String?, attempt: Int, waits: Int, retryable: Bool,
    nextDoneProbability: Double? = nil, intent: Double? = nil, loadingWindowOpen: Bool = true,
    settles: Bool = true, maxAttempts: Int? = nil, keepLooking: Bool = false, anomalyRechecked: Bool = false
  ) -> PostAction {
    if let anomaly, anomaly > thresholds.anomaly {
      // An unsure anomaly is looked at once more with a stricter question (`anomalyRechecked`
      // then true) before the plan is rethought.
      if !anomalyRechecked, anomaly <= thresholds.anomalyStrong { return .wait }
      return .escalate(.anomaly)
    }
    if let postcondition, postcondition >= thresholds.postcondition { return .done }
    // System 1 itself is sure the step worked and the postcondition is merely unsure (the
    // postcondition was written before anyone saw the result and is often vague or compound).
    let post = postcondition ?? 1
    let nextDone = next == "done" ? (nextDoneProbability ?? 0) : 0
    let intentOK = (intent ?? 0) >= thresholds.intentDone && next != "escalate" && next != "retry"
    if post >= thresholds.postconditionFloor,
      intentOK || nextDone >= thresholds.nextDoneStrong
    {
      return .done
    }
    if post >= thresholds.postconditionNotNo, nextDone >= thresholds.nextDone { return .done }
    if next == "escalate" { return .escalate(.decisionRequested) }
    if next == "wait" { return loadingWindowOpen ? .wait : .escalate(.postconditionFailed) }
    // Navigation (open_url, open_app) cannot be repeated and the alternative is a repair by
    // System 2: keep looking while the result may still arrive (Spotify showed an empty panel
    // for over two seconds after spotify:search:…).
    if keepLooking { return .wait }
    // `settles` is false for scrolling: nothing loads, and an unmet goal ("scroll to the end")
    // needs another scroll, not another look.
    if settles, waits < thresholds.maxWaits, waits == 0 || next == "done" {
      // The first observation can still show the previous screen, even when S1 suggests
      // retrying. Check again before repeating the action or escalating a weak result.
      return .wait
    }
    if retryable, attempt < (maxAttempts ?? thresholds.maxAttempts) { return .retry }
    return .escalate(.postconditionFailed)
  }
}

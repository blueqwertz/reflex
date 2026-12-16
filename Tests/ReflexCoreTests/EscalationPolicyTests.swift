import Foundation
import Testing

@testable import ReflexCore

@Suite struct EscalationPolicyTests {
  let policy = EscalationPolicy(thresholds: EscalationThresholds())

  @Test func grounding() {
    let sure = Answer.choice(choice: "e1", confidence: 0.95, probabilities: ["e1": 0.95, "e2": 0.03])
    #expect(policy.judgeGrounding(sure, noneLabel: "none") == .accept("e1"))
    let weak = Answer.choice(choice: "e1", confidence: 0.6, probabilities: ["e1": 0.6, "e2": 0.4])
    #expect(policy.judgeGrounding(weak, noneLabel: "none") == .uncertain(.lowConfidence))
    let close = Answer.choice(choice: "e1", confidence: 0.9, probabilities: ["e1": 0.55, "e2": 0.45])
    #expect(policy.judgeGrounding(close, noneLabel: "none") == .uncertain(.ambiguous))
    let none = Answer.choice(choice: "none", confidence: 0.99, probabilities: ["none": 0.99])
    #expect(policy.judgeGrounding(none, noneLabel: "none") == .uncertain(.noMatchingElement))
    #expect(policy.judgeGrounding(nil, noneLabel: "none") == .uncertain(.lowConfidence))
  }

  @Test func box() {
    let box = NormalizedBox(top: 0.1, bottom: 0.2, left: 0.3, right: 0.4)
    #expect(policy.acceptBox(.box(box, confidence: 0.9)) == box)
    #expect(policy.acceptBox(.box(box, confidence: nil)) == nil)
    #expect(policy.acceptBox(.box(box, confidence: 0.3)) == nil)
    #expect(policy.acceptBox(.box(NormalizedBox(top: 0.5, bottom: 0.2, left: 0.3, right: 0.4), confidence: 0.9)) == nil)
  }

  @Test func confirmation() {
    #expect(policy.needsConfirmation(planRisk: .irreversible, riskProbability: 0))
    #expect(!policy.needsConfirmation(planRisk: .reversible, riskProbability: 0.2))
    #expect(policy.needsConfirmation(planRisk: .none, riskProbability: 0.8))
    #expect(policy.preconditionHolds(nil))
    #expect(!policy.preconditionHolds(0.2))
  }

  @Test func postAction() {
    #expect(policy.judgePostAction(postcondition: 0.9, anomaly: 0.1, next: "done", attempt: 1, waits: 0, retryable: true) == .done)
    #expect(policy.judgePostAction(postcondition: 0.9, anomaly: 0.9, next: "done", attempt: 1, waits: 0, retryable: true) == .escalate(.anomaly))
    #expect(policy.judgePostAction(postcondition: 0.2, anomaly: 0, next: "escalate", attempt: 1, waits: 0, retryable: true) == .escalate(.decisionRequested))
    #expect(policy.judgePostAction(postcondition: 0.5, anomaly: 0, next: "done", attempt: 1, waits: 0, retryable: true) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.5, anomaly: 0, next: "wait", attempt: 1, waits: 3, retryable: true) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.5, anomaly: 0, next: "wait", attempt: 1, waits: 0, retryable: true, loadingWindowOpen: false) == .escalate(.postconditionFailed))
    #expect(policy.judgePostAction(postcondition: 0.9, anomaly: 0, next: "wait", attempt: 1, waits: 0, retryable: true, loadingWindowOpen: false) == .done)
    #expect(policy.judgePostAction(postcondition: 0.1, anomaly: 0, next: "retry", attempt: 2, waits: 0, retryable: true) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.1, anomaly: 0, next: "retry", attempt: 2, waits: 1, retryable: true) == .escalate(.postconditionFailed))
    #expect(policy.judgePostAction(postcondition: 0.1, anomaly: 0, next: "retry", attempt: 1, waits: 1, retryable: false) == .escalate(.postconditionFailed))
  }

  /// Scrolling: no look-again for loading, scroll again (up to the scroll limit) instead.
  @Test func scrollingRepeatsInsteadOfWaiting() throws {
    #expect(policy.judgePostAction(postcondition: 0.02, anomaly: 0, next: "done", attempt: 1, waits: 0, retryable: true, settles: false, maxAttempts: 5) == .retry)
    #expect(policy.judgePostAction(postcondition: 0.02, anomaly: 0, next: "done", attempt: 4, waits: 0, retryable: true, settles: false, maxAttempts: 5) == .retry)
    #expect(policy.judgePostAction(postcondition: 0.02, anomaly: 0, next: "done", attempt: 5, waits: 0, retryable: true, settles: false, maxAttempts: 5) == .escalate(.postconditionFailed))
    #expect(policy.judgePostAction(postcondition: 0.02, anomaly: 0, next: "wait", attempt: 1, waits: 0, retryable: true, settles: false, maxAttempts: 5) == .wait)
  }

  /// Navigation keeps looking instead of escalating while the result may still arrive.
  @Test func navigationKeepsLooking() throws {
    #expect(policy.judgePostAction(postcondition: 0.03, anomaly: 0, next: "done", attempt: 1, waits: 3, retryable: false, keepLooking: true) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.03, anomaly: 0, next: "done", attempt: 1, waits: 3, retryable: false, keepLooking: false) == .escalate(.postconditionFailed))
    #expect(policy.judgePostAction(postcondition: 0.03, anomaly: 0, next: "escalate", attempt: 1, waits: 0, retryable: false, keepLooking: true) == .escalate(.decisionRequested))
  }

  /// The orf.at case: page open, `next` done 0.93, compound postcondition only 0.55.
  @Test func confidentDoneWithUnsurePostconditionIsDone() throws {
    #expect(policy.judgePostAction(postcondition: 0.55, anomaly: 0.05, next: "done", attempt: 1, waits: 0, retryable: false, nextDoneProbability: 0.93) == .done)
    // The headline case: next done 0.94, postcondition 0.2 → done; the search that never ran
    // (postcondition 0.01, next done 0.77) is not.
    #expect(policy.judgePostAction(postcondition: 0.2, anomaly: 0.05, next: "done", attempt: 1, waits: 0, retryable: false, nextDoneProbability: 0.94) == .done)
    #expect(policy.judgePostAction(postcondition: 0.01, anomaly: 0.05, next: "done", attempt: 1, waits: 0, retryable: false, nextDoneProbability: 0.77) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.3, anomaly: 0.05, next: "wait", attempt: 1, waits: 0, retryable: false, intent: 0.9) == .done)
    #expect(policy.judgePostAction(postcondition: 0.05, anomaly: 0.05, next: "wait", attempt: 1, waits: 0, retryable: false, intent: 0.9) == .wait)
    // A clear no stays a failure, a weak done still waits.
    #expect(policy.judgePostAction(postcondition: 0.1, anomaly: 0.05, next: "done", attempt: 1, waits: 0, retryable: false, nextDoneProbability: 0.93) == .wait)
    #expect(policy.judgePostAction(postcondition: 0.55, anomaly: 0.05, next: "done", attempt: 1, waits: 0, retryable: false, nextDoneProbability: 0.7) == .wait)
    // Stored thresholds without the new fields decode with their start values.
    let old = #"{"groundingConfidence":0.9,"groundingMargin":0.3,"precondition":0.5,"risk":0.5,"postcondition":0.8,"maxAttempts":2,"anomaly":0.6,"boxConfidence":0.6,"maxWaits":3}"#
    let t = try JSONDecoder().decode(EscalationThresholds.self, from: Data(old.utf8))
    #expect(t.groundingConfidence == 0.9)
    #expect(t.nextDone == 0.85)
  }

  @Test func thresholdsPerModelFallBackToDefault() {
    var settings = ReflexSettings()
    var custom = EscalationThresholds()
    custom.risk = 0.2
    settings.thresholdsByModel["jev-1.14.0"] = custom
    #expect(settings.thresholds(forDecisionModel: "jev-1.14.0").risk == 0.2)
    #expect(settings.thresholds(forDecisionModel: "other") == EscalationThresholds())
  }

  @Test func statusDotColors() {
    #expect(StatusDot(AgentStatus(phase: .acting, activity: "", mind: .system1)) == .acting)
    #expect(StatusDot(AgentStatus(phase: .planning, activity: "")) == .thinking)
    #expect(StatusDot(AgentStatus(phase: .confirming, activity: "")) == .waiting)
    #expect(StatusDot(AgentStatus(phase: .failed, activity: "")) == .error)
    #expect(StatusDot(AgentStatus(phase: .done, activity: "")).fadesOut)
  }
}

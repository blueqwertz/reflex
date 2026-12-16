import Foundation
import Testing

@testable import ReflexCore

/// A repair may not repeat a failed try on the same step unchanged, nor contradict it by scrolling
/// away from the element that was pressed. The second proposal is judged the same way; the task
/// then stops instead of looping.
@Suite struct RepairGuardTests {
  private func step(_ id: String, _ action: Action, target: String?) -> Step {
    Step(id: id, intent: "Schritt \(id)", action: action,
      target: target.map { TargetSpec(description: $0) }, postcondition: "ok", risk: .none)
  }

  private func patch(_ steps: [Step]) -> PlanPatch {
    PlanPatch(decision: .patch, fromStepId: "s2", steps: steps)
  }

  private let pressed = FailedAttempt(stepId: "s2", action: .press, target: "Artikel Schlagzeile",
    reason: .lowConfidence, evidence: "box conf 0.22")

  @Test func noFailedTriesAcceptsEverything() {
    let proposal = patch([step("s2", .press, target: "Artikel Schlagzeile")])
    #expect(RepairGuard.judge(proposal, currentStepId: "s2", failures: []) == .accept)
  }

  @Test func repeatedTryIsRejectedWithItsEvidence() throws {
    let proposal = patch([step("s2", .press, target: "artikel schlagzeile ")])
    let check = RepairGuard.judge(proposal, currentStepId: "s2", failures: [pressed])
    guard case .reject(let why) = check else { Issue.record("expected rejection"); return }
    #expect(why.contains("press on Artikel Schlagzeile failed (lowConfidence), box conf 0.22"))
    #expect(why.contains("Choose another strategy"))
  }

  @Test func retryAfterAnEscalationOrAFailedStartIsAllowed() {
    // System 1 only asked to escalate, or the action never started: the same try may come again.
    let asked = FailedAttempt(stepId: "s2", action: .press, target: "Artikel Schlagzeile", reason: .decisionRequested)
    #expect(RepairGuard.judge(patch([step("s2", .press, target: "Artikel Schlagzeile")]), currentStepId: "s2", failures: [asked]) == .accept)
    let notStarted = FailedAttempt(stepId: "s2", action: .press, target: "Artikel Schlagzeile", reason: .actionFailed)
    #expect(RepairGuard.judge(patch([step("s2", .press, target: "Artikel Schlagzeile")]), currentStepId: "s2", failures: [notStarted]) == .accept)
  }

  @Test func differentElementOrActionIsAccepted() {
    #expect(RepairGuard.judge(patch([step("s2", .press, target: "Anderer Link")]), currentStepId: "s2", failures: [pressed]) == .accept)
    #expect(RepairGuard.judge(patch([step("s2", .key("cmd+l"), target: nil)]), currentStepId: "s2", failures: [pressed]) == .accept)
  }

  @Test func scrollingAwayFromThePressedTargetIsRejected() {
    let proposal = patch([step("s2", Action(kind: .scroll, direction: .down), target: "Artikel Schlagzeile")])
    guard case .reject(let why) = RepairGuard.judge(proposal, currentStepId: "s2", failures: [pressed]) else {
      Issue.record("expected rejection"); return
    }
    #expect(why.contains("scrolls where the failed try pressed"))
  }

  @Test func scrollToRevealAnotherTargetIsAccepted() {
    let proposal = patch([step("s2", Action(kind: .scroll, direction: .down), target: nil)])
    #expect(RepairGuard.judge(proposal, currentStepId: "s2", failures: [pressed]) == .accept)
  }

  @Test func failuresOfOtherStepsDoNotCount() {
    let proposal = patch([step("s2", .press, target: "Artikel Schlagzeile")])
    let other = FailedAttempt(stepId: "s1", action: .press, target: "Artikel Schlagzeile", reason: .actionFailed)
    #expect(RepairGuard.judge(proposal, currentStepId: "s2", failures: [other]) == .accept)
  }

  @Test func endingPatchesAreNeverRejected() {
    #expect(RepairGuard.judge(PlanPatch(decision: .ask, question: "Welcher Artikel?"), currentStepId: "s2", failures: [pressed]) == .accept)
    #expect(RepairGuard.judge(PlanPatch(decision: .abort, reason: "nicht möglich"), currentStepId: "s2", failures: [pressed]) == .accept)
    #expect(RepairGuard.judge(PlanPatch(decision: .done), currentStepId: "s2", failures: [pressed]) == .accept)
  }

  @Test func oneRejectionIsAllowedBeforeTheTaskStops() {
    #expect(RepairGuard.maxRejections == 1)
  }
}

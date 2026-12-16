import Foundation
import Testing

@testable import ReflexCore

/// A second box look is a guarded exception to the box threshold: repeated, reversible, and only
/// accepted when two independent boxes agree. The threshold itself is never lowered.
@Suite struct BoxRecheckTests {
  private let policy = EscalationPolicy(thresholds: EscalationThresholds())
  private let box = NormalizedBox(top: 0.20, bottom: 0.30, left: 0.40, right: 0.60)

  @Test func uncertainBoxIsRechecked() {
    #expect(BoxRecheck.shouldRecheck(risk: .none, confidence: 0.5, threshold: 0.6))
    #expect(BoxRecheck.shouldRecheck(risk: .reversible, confidence: 0.45, threshold: 0.6))
  }

  @Test func irreversibleStepsAndVeryLowOrMissingConfidenceAreNotRechecked() {
    #expect(!BoxRecheck.shouldRecheck(risk: .irreversible, confidence: 0.5, threshold: 0.6))
    #expect(!BoxRecheck.shouldRecheck(risk: .none, confidence: 0.2, threshold: 0.6))
    #expect(!BoxRecheck.shouldRecheck(risk: .none, confidence: nil, threshold: 0.6))
    #expect(!BoxRecheck.shouldRecheck(risk: .none, confidence: 0.7, threshold: 0.6))
  }

  @Test func agreeingSecondBoxIsAccepted() {
    let second = NormalizedBox(top: 0.22, bottom: 0.32, left: 0.41, right: 0.61)
    #expect(BoxRecheck.accept(first: box, second: second, confidence: 0.65) == second)
  }

  @Test func disagreeingOrUnconfidentSecondBoxIsRejected() {
    let far = NormalizedBox(top: 0.70, bottom: 0.80, left: 0.10, right: 0.30)
    #expect(BoxRecheck.accept(first: box, second: far, confidence: 0.9) == nil)
    #expect(BoxRecheck.accept(first: box, second: box, confidence: 0.3) == nil)
    #expect(BoxRecheck.accept(first: box, second: box, confidence: nil) == nil)
    #expect(BoxRecheck.accept(first: box, second: nil, confidence: 0.9) == nil)
    let inverted = NormalizedBox(top: 0.5, bottom: 0.4, left: 0.4, right: 0.6)
    #expect(BoxRecheck.accept(first: box, second: inverted, confidence: 0.9) == nil)
  }

  @Test func generalThresholdIsUnchanged() {
    // The ordinary accept path still needs the configured confidence.
    #expect(policy.acceptBox(.box(box, confidence: 0.55)) == nil)
    #expect(policy.acceptBox(.box(box, confidence: 0.6)) == box)
  }
}

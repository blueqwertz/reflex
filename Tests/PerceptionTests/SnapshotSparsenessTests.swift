import AIComputerDriverKit
import Foundation
import Testing

@testable import Perception
@testable import ReflexCore

/// A Spotify-like answer: the window and its four title-bar buttons, nothing else.
private func chromeOnlySnapshot(truncated: Bool = false) -> DriverSnapshotResult {
  let e: [DriverElement] = [
    DriverElement(index: 0, role: "AXWindow", label: "Spotify"),
    DriverElement(index: 1, parentIndex: 0, role: "AXButton", subrole: "AXCloseButton"),
    DriverElement(index: 2, parentIndex: 0, role: "AXButton", subrole: "AXMinimizeButton"),
    DriverElement(index: 3, parentIndex: 0, role: "AXButton", subrole: "AXZoomButton"),
    DriverElement(index: 4, parentIndex: 0, role: "AXButton", subrole: "AXFullScreenButton"),
  ]
  return DriverSnapshotResult(
    snapshotId: "s1", target: DriverTarget(pid: 500, windowId: 9), windowTitle: "Spotify",
    elements: e, truncated: truncated)
}

/// Window with `count` content elements (static texts) besides its chrome.
private func snapshot(content count: Int) -> DriverSnapshotResult {
  var e = [DriverElement(index: 0, role: "AXWindow", label: "Notizen")]
  for i in 0..<count {
    e.append(DriverElement(index: i + 1, parentIndex: 0, role: "AXStaticText", value: "Zeile \(i)"))
  }
  return DriverSnapshotResult(
    snapshotId: "s2", target: DriverTarget(pid: 500, windowId: 9), elements: e)
}

@Suite struct SnapshotSparsenessTests {
  @Test func windowChromeOnlyIsSparse() {
    #expect(SnapshotSparseness.assess(chromeOnlySnapshot()) == .sparse(contentElements: 0))
  }

  @Test func emptyTreeIsSparse() {
    let empty = DriverSnapshotResult(
      snapshotId: "s3", target: DriverTarget(pid: 500, windowId: 9), elements: [], degradedReason: "axTreeEmpty")
    #expect(SnapshotSparseness.assess(empty) == .sparse(contentElements: 0))
  }

  @Test func truncatedTreeIsAdequateEvenWhenChromeHeavy() {
    #expect(SnapshotSparseness.assess(chromeOnlySnapshot(truncated: true)) == .adequate)
  }

  @Test func threeContentElementsIsTheBoundary() {
    #expect(SnapshotSparseness.assess(snapshot(content: 2)) == .sparse(contentElements: 2))
    #expect(SnapshotSparseness.assess(snapshot(content: 3)) == .adequate)
  }

  @Test func chromeMatchesOnlyWindowAndTitleBarButtons() {
    // A plain button with a label is content, not chrome.
    let button = DriverElement(index: 1, role: "AXButton", label: "Abspielen")
    let zoom = DriverElement(index: 2, role: "AXButton", subrole: "AXZoomButton")
    let toolbarButton = DriverElement(index: 3, role: "AXButton", subrole: "AXToolbarButton")
    #expect(!SnapshotSparseness.isChrome(button))
    #expect(SnapshotSparseness.isChrome(zoom))
    #expect(!SnapshotSparseness.isChrome(toolbarButton))
  }
}

@Suite struct SparseRecoveryPolicyTests {
  private let t0 = Date(timeIntervalSince1970: 1_000)

  @Test func adequateSnapshotNeverSchedulesRecovery() {
    var policy = SparseRecoveryPolicy()
    policy.noteSnapshot(pid: 7, .adequate)
    #expect(!policy.isPending(pid: 7))
    #expect(policy.takeRecoveryDue(pid: 7, now: t0) == false)
  }

  @Test func sparseSnapshotSchedulesOneRecoveryForNextObservation() {
    var policy = SparseRecoveryPolicy()
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
    #expect(policy.isPending(pid: 7))
    #expect(policy.takeRecoveryDue(pid: 7, now: t0) == true)
    // Consumed: the observation after that does not recover again.
    #expect(policy.takeRecoveryDue(pid: 7, now: t0.addingTimeInterval(60)) == false)
    #expect(policy.attemptsUsed(pid: 7) == 1)
  }

  @Test func pidsAreIndependent() {
    var policy = SparseRecoveryPolicy()
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
    #expect(policy.takeRecoveryDue(pid: 8, now: t0) == false)
    #expect(policy.takeRecoveryDue(pid: 7, now: t0) == true)
  }

  @Test func intervalDefersRecoveryWithoutLosingIt() {
    var policy = SparseRecoveryPolicy(maxAttempts: 3, minInterval: 10)
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
    #expect(policy.takeRecoveryDue(pid: 7, now: t0) == true)
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
    // Too soon after the last attempt: stays pending, no attempt spent.
    #expect(policy.takeRecoveryDue(pid: 7, now: t0.addingTimeInterval(5)) == false)
    #expect(policy.isPending(pid: 7))
    #expect(policy.attemptsUsed(pid: 7) == 1)
    #expect(policy.takeRecoveryDue(pid: 7, now: t0.addingTimeInterval(10)) == true)
    #expect(policy.attemptsUsed(pid: 7) == 2)
  }

  @Test func budgetCapsAttemptsPerSparseEpisode() {
    var policy = SparseRecoveryPolicy(maxAttempts: 2, minInterval: 0)
    var now = t0
    for _ in 0..<2 {
      policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
      #expect(policy.takeRecoveryDue(pid: 7, now: now) == true)
      now = now.addingTimeInterval(1)
    }
    // Budget spent: still sparse, but nothing more is scheduled.
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
    #expect(!policy.isPending(pid: 7))
    #expect(policy.takeRecoveryDue(pid: 7, now: now.addingTimeInterval(100)) == false)
    #expect(policy.attemptsUsed(pid: 7) == 2)
  }

  @Test func adequateSnapshotEndsTheEpisodeAndRestoresBudget() {
    var policy = SparseRecoveryPolicy(maxAttempts: 1, minInterval: 0)
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 0))
    #expect(policy.takeRecoveryDue(pid: 7, now: t0) == true)
    policy.noteSnapshot(pid: 7, .adequate)
    #expect(policy.attemptsUsed(pid: 7) == 0)
    policy.noteSnapshot(pid: 7, .sparse(contentElements: 1))
    #expect(policy.takeRecoveryDue(pid: 7, now: t0.addingTimeInterval(1)) == true)
  }
}

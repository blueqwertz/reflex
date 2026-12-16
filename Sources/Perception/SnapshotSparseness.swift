import AIComputerDriverKit
import Foundation

/// Tells a snapshot with real content from one that only carries the window frame.
///
/// Seen in the wild: Spotify and other Chromium/CEF-embedded apps answer a snapshot with the
/// window and its four title-bar buttons (five elements) while the content tree stays unbuilt
/// until accessibility is requested. The driver does not flag that (`degradedReason` is nil), so
/// the host has to judge it.
enum SnapshotSparseness: Equatable {
  case adequate
  /// `contentElements` counts everything that is not window chrome.
  case sparse(contentElements: Int)

  /// Fewer content elements than this and the snapshot counts as sparse.
  static let minContentElements = 3

  /// Title-bar buttons, the only children a bare window has.
  static let chromeSubroles: Set<String> = [
    "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
  ]

  static func isChrome(_ element: DriverElement) -> Bool {
    if element.role == "AXWindow" { return true }
    return element.role == "AXButton" && chromeSubroles.contains(element.subrole ?? "")
  }

  static func assess(_ snapshot: DriverSnapshotResult) -> SnapshotSparseness {
    // A truncated tree was clamped by the element bound, so it is full by definition.
    if snapshot.truncated { return .adequate }
    let content = snapshot.elements.filter { !isChrome($0) }.count
    return content < minContentElements ? .sparse(contentElements: content) : .adequate
  }
}

/// Rate-limit background re-enablement per app. Only the next normal observation
/// reads the rebuilt tree so concurrent visual decisions retain valid element tokens.
struct SparseRecoveryPolicy {
  var maxAttempts: Int
  var minInterval: TimeInterval

  private var pending: Set<Int> = []
  private var attempts: [Int: Int] = [:]
  private var lastAttempt: [Int: Date] = [:]

  init(maxAttempts: Int = 3, minInterval: TimeInterval = 10) {
    self.maxAttempts = maxAttempts
    self.minInterval = minInterval
  }

  /// Records the outcome of a snapshot of `pid`. Sparse with budget left: recovery is pending.
  mutating func noteSnapshot(pid: Int, _ sparseness: SnapshotSparseness) {
    switch sparseness {
    case .adequate:
      pending.remove(pid)
      attempts[pid] = nil
      lastAttempt[pid] = nil
    case .sparse:
      if attempts[pid, default: 0] < maxAttempts {
        pending.insert(pid)
      } else {
        pending.remove(pid)
      }
    }
  }

  /// Whether this observation should run a recovery first. Taking it consumes one attempt; when
  /// the interval since the last attempt has not passed, it stays pending for a later observation.
  mutating func takeRecoveryDue(pid: Int, now: Date) -> Bool {
    guard pending.contains(pid) else { return false }
    if let last = lastAttempt[pid], now.timeIntervalSince(last) < minInterval { return false }
    pending.remove(pid)
    attempts[pid, default: 0] += 1
    lastAttempt[pid] = now
    return true
  }

  func isPending(pid: Int) -> Bool { pending.contains(pid) }
  func attemptsUsed(pid: Int) -> Int { attempts[pid, default: 0] }
}

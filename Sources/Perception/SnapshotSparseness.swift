import Foundation
import ReflexCore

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

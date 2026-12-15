import Foundation

/// One earlier request of the session (a task or a direct answer) and what came of it.
public struct EarlierRequest: Sendable, Equatable {
  public var request: String
  /// "beantwortet: …", "erledigt", "fehlgeschlagen: …", with the shown answer when there was one.
  public var outcome: String
  public var at: Date

  public init(request: String, outcome: String, at: Date = Date()) {
    self.request = request
    self.outcome = outcome
    self.at = at
  }

  /// One line for a prompt.
  public var line: String {
    let flat = outcome.replacingOccurrences(of: "\n", with: " ")
    return "\(request) → \(flat.count > 600 ? String(flat.prefix(600)) + "…" : flat)"
  }
}

/// Whether a new request builds on the earlier ones ("und in Berlin?", "schick das Lion",
/// "mach dasselbe für den Downloads-Ordner"): System 1 decides on every request, so unrelated
/// requests stay free of old context and related ones get it. Like a compactor that keeps only
/// what the next turn needs.
public enum ContextCarry {
  static let questionID = "continues"
  /// Older entries are never carried.
  public static let maxAge: TimeInterval = 30 * 60
  public static let maxEntries = 6

  /// The recent entries worth asking about, oldest first.
  public static func recent(_ earlier: [EarlierRequest], now: Date = Date()) -> [EarlierRequest] {
    Array(earlier.filter { now.timeIntervalSince($0.at) <= maxAge }.suffix(maxEntries))
  }

  public static func question(earlier: [EarlierRequest]) -> Question {
    Question(
      id: questionID,
      instructions:
        "The new request builds on one of the earlier requests listed: it refers to something from them (\"das\", \"dort\", \"nochmal\", \"und in Berlin?\", a result or answer they produced) or continues the same job. A new, self-contained request does not.",
      kind: .yesNo(whenTrue: "builds on them", whenFalse: "self-contained"))
  }

  public static func state(_ request: String, earlier: [EarlierRequest]) -> String {
    var lines = ["Earlier requests in this session, oldest first:"]
    lines += earlier.map { "- " + $0.line }
    lines.append("New request: \(request)")
    return lines.joined(separator: "\n")
  }

  /// The earlier entries the new request needs: all recent ones when System 1 says it builds on
  /// them (from 0.5), none otherwise or without an answer.
  public static func select(
    _ request: String, earlier: [EarlierRequest], decision: any DecisionModel, now: Date = Date()
  ) async -> [EarlierRequest] {
    let recent = recent(earlier, now: now)
    guard !recent.isEmpty else { return [] }
    let ask = DecisionRequest(state: state(request, earlier: recent), questions: [question(earlier: recent)])
    guard let result = try? await decision.decide(ask), let p = result.answers[questionID]?.yesProbability else {
      return []
    }
    return p >= 0.5 ? recent : []
  }
}

import Foundation

/// One task as the history window shows it, folded from the decision log.
public struct TaskHistoryItem: Sendable, Equatable, Identifiable {
  public var id: String
  public var started: Date
  public var ended: Date?
  public var request: String
  /// `succeeded`, `failed: …`, `stopped`, … ; nil while the log has no task line (crash, still running).
  public var outcome: String?
  public var succeeded: Bool
  public var durationSeconds: Double?
  public var decisionCalls: Int
  public var reasoningCalls: Int
  public var escalations: [String]
  /// `provider:modelId` of every model that answered, in first-use order.
  public var models: [String]
  public var events: [DecisionLogEntry] = []

  public init(
    id: String, started: Date, ended: Date? = nil, request: String = "", outcome: String? = nil,
    succeeded: Bool = false, durationSeconds: Double? = nil, decisionCalls: Int = 0, reasoningCalls: Int = 0,
    escalations: [String] = [], models: [String] = []
  ) {
    self.id = id
    self.started = started
    self.ended = ended
    self.request = request
    self.outcome = outcome
    self.succeeded = succeeded
    self.durationSeconds = durationSeconds
    self.decisionCalls = decisionCalls
    self.reasoningCalls = reasoningCalls
    self.escalations = escalations
    self.models = models
  }
}

public enum TaskHistory {
  /// Groups entries by task, newest task first. Counts come from the task line when present,
  /// otherwise from the entries seen.
  public static func summarize(_ entries: [DecisionLogEntry]) -> [TaskHistoryItem] {
    var items: [String: TaskHistoryItem] = [:]
    var order: [String] = []
    let ordered = entries.sorted { $0.time < $1.time }
    for entry in ordered {
      var item = items[entry.taskId] ?? {
        order.append(entry.taskId)
        return TaskHistoryItem(id: entry.taskId, started: entry.time)
      }()
      item.ended = entry.time
      if let provider = entry.provider, let model = entry.modelId {
        let key = "\(provider):\(model)"
        if !item.models.contains(key) { item.models.append(key) }
      }
      switch entry.kind {
      case .decision: item.decisionCalls += 1
      case .reasoning: item.reasoningCalls += 1
      case .escalation: if let reason = entry.reason { item.escalations.append(reason) }
      case .action, .wait, .postCheck, .observe: break
      case .taskStart: item.request = entry.detail ?? ""
      case .task:
        if let stats = entry.stats {
          item.request = stats.request
          item.succeeded = stats.succeeded
          item.outcome = stats.outcome.isEmpty ? entry.detail : stats.outcome
          item.durationSeconds = stats.durationSeconds
          item.decisionCalls = stats.decisionCalls
          item.reasoningCalls = stats.reasoningCalls
          item.escalations = stats.escalations
        } else {
          item.outcome = entry.detail
        }
      }
      items[entry.taskId] = item
    }
    let events = Dictionary(grouping: ordered.filter { $0.kind != .task && $0.kind != .taskStart }, by: \.taskId)
    return order.compactMap { id in
      guard var item = items[id] else { return nil }
      item.events = events[id] ?? []
      return item
    }.sorted { $0.started > $1.started }
  }

  /// Reads the newest `days` log files of `directory` and summarizes them. Unreadable lines are
  /// skipped, so one broken line does not hide the history.
  public static func load(directory: URL, days: Int = 14) -> [TaskHistoryItem] {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    let logs = files.filter { $0.lastPathComponent.hasPrefix("decisions-") && $0.pathExtension == "jsonl" }
      .sorted { $0.lastPathComponent > $1.lastPathComponent }
      .prefix(days)
    return summarize(logs.reversed().flatMap { DecisionLog.readLenient($0) })
  }
}

extension DecisionLog {
  /// Like `read`, but skips lines that do not decode.
  public static func readLenient(_ url: URL) -> [DecisionLogEntry] {
    let decoder = Self.decoder()
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return text.split(separator: "\n").compactMap { try? decoder.decode(DecisionLogEntry.self, from: Data($0.utf8)) }
  }
}

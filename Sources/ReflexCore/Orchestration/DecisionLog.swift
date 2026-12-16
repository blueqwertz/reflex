import Foundation

/// One line of the decision log (JSONL). Everything needed to judge thresholds offline and to
/// replay a decision against another model (HANDOFF §9 M3, §11 rule 6).
public struct DecisionLogEntry: Codable, Sendable, Equatable {
  public enum Kind: String, Codable, Sendable {
    case decision, reasoning, escalation, action, task, taskStart, wait, postCheck
    /// A snapshot (and screenshot) of the app: how long perception took.
    case observe
  }

  public var time: Date
  public var taskId: String
  public var kind: Kind
  public var stepId: String?
  /// `pre`, `box`, `post` for decisions; `plan`, `repair` for reasoning.
  public var phase: String?
  public var role: ModelRole?
  public var provider: String?
  public var modelId: String?
  public var answeredBy: String?
  public var latencyMs: Double?
  public var stateHash: String?
  public var state: String?
  public var imageRefs: [String]?
  public var questions: [Question]?
  public var answers: [String: Answer]?
  public var inputTokens: Int?
  public var reason: String?
  public var detail: String?
  public var stats: TaskStats?
  public var trace: TaskTraceDetails?

  public init(
    time: Date = Date(), taskId: String, kind: Kind, stepId: String? = nil, phase: String? = nil,
    role: ModelRole? = nil, provider: String? = nil, modelId: String? = nil,
    answeredBy: String? = nil, latencyMs: Double? = nil, stateHash: String? = nil,
    state: String? = nil, imageRefs: [String]? = nil, questions: [Question]? = nil,
    answers: [String: Answer]? = nil, inputTokens: Int? = nil, reason: String? = nil,
    detail: String? = nil, stats: TaskStats? = nil, trace: TaskTraceDetails? = nil
  ) {
    self.time = time
    self.taskId = taskId
    self.kind = kind
    self.stepId = stepId
    self.phase = phase
    self.role = role
    self.provider = provider
    self.modelId = modelId
    self.answeredBy = answeredBy
    self.latencyMs = latencyMs
    self.stateHash = stateHash
    self.state = state
    self.imageRefs = imageRefs
    self.questions = questions
    self.answers = answers
    self.inputTokens = inputTokens
    self.reason = reason
    self.detail = detail
    self.stats = stats
    self.trace = trace
  }
}

/// Additional call details kept alongside the replayable Jev request and response.
public struct TaskTraceDetails: Codable, Sendable, Equatable {
  public var parameters: [String: String]?
  public var response: String?
  public var error: String?
  public var waitSeconds: Double?

  public init(parameters: [String: String]? = nil, response: String? = nil,
              error: String? = nil, waitSeconds: Double? = nil) {
    self.parameters = parameters
    self.response = response
    self.error = error
    self.waitSeconds = waitSeconds
  }

  public static func formattedJSON<T: Encodable>(_ value: T) -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
  }
}

/// Per-task numbers for the benchmark table (HANDOFF §10).
public struct TaskStats: Codable, Sendable, Equatable {
  public var request: String
  public var succeeded: Bool
  public var outcome: String
  public var durationSeconds: Double
  public var decisionCalls: Int
  public var reasoningCalls: Int
  public var stepsDone: Int
  public var escalations: [String]
  /// App version and git commit of the build that ran the task.
  public var build: String?
  /// Steps Jev chose and did itself (System 1 loop) before any plan.
  public var handSteps: Int?
  /// Post-checks settled by facts (AX state, address, focus) instead of a model judgment.
  public var verifiedChecks: Int?

  public init(
    request: String = "", succeeded: Bool = false, outcome: String = "", durationSeconds: Double = 0,
    decisionCalls: Int = 0, reasoningCalls: Int = 0, stepsDone: Int = 0, escalations: [String] = []
  ) {
    self.request = request
    self.succeeded = succeeded
    self.outcome = outcome
    self.durationSeconds = durationSeconds
    self.decisionCalls = decisionCalls
    self.reasoningCalls = reasoningCalls
    self.stepsDone = stepsDone
    self.escalations = escalations
  }
}

/// Appends entries as JSON lines to `<directory>/decisions-YYYY-MM-DD.jsonl`. Images, when
/// enabled, go to `<directory>/images/<ref>.<ext>` so the replay tool can resend them.
public actor DecisionLog {
  public let directory: URL
  private let saveImages: Bool
  private let encoder: JSONEncoder
  private var handle: FileHandle?
  private var currentFile: URL?
  private let log = ReflexLog.logger("decision-log")

  public init(directory: URL = SettingsStore.supportDirectory.appendingPathComponent("Logs"), saveImages: Bool = false) {
    self.directory = directory
    self.saveImages = saveImages
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var value = encoder.singleValueContainer()
      try value.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
    }
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    self.encoder = encoder
  }

  public static func fileName(for date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "decisions-%04d-%02d-%02d.jsonl", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  public func append(_ entry: DecisionLogEntry) {
    do {
      let url = directory.appendingPathComponent(Self.fileName(for: entry.time))
      if url != currentFile {
        try? handle?.close()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
          _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try FileHandle(forWritingTo: url)
        try handle?.seekToEnd()
        currentFile = url
      }
      var line = try encoder.encode(entry)
      line.append(0x0A)
      try handle?.write(contentsOf: line)
    } catch {
      log.error("decision log write failed: \(String(describing: error))")
    }
  }

  /// Saves an image as `images/<taskId>-<ref>.<ext>`: refs repeat across launches, task ids do not.
  public func store(_ image: ImageAsset, taskId: String) {
    guard saveImages else { return }
    let dir = directory.appendingPathComponent("images", isDirectory: true)
    let ext = image.format == .png ? "png" : "jpg"
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? image.data.write(to: dir.appendingPathComponent("\(Self.imageStem(taskId: taskId, ref: image.ref)).\(ext)"))
  }

  public static func imageStem(taskId: String, ref: String) -> String {
    let safe = { (s: String) in String(s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }) }
    return "\(safe(taskId))-\(safe(ref))"
  }

  public func close() {
    try? handle?.close()
    handle = nil
    currentFile = nil
  }

  static func decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let value = try decoder.singleValueContainer()
      let text = try value.decode(String.self)
      if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
        return date
      }
      if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
      throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid log timestamp")
    }
    return decoder
  }

  /// Reads every entry of a JSONL file (for the replay tool).
  public static func read(_ url: URL) throws -> [DecisionLogEntry] {
    let decoder = Self.decoder()
    let text = try String(contentsOf: url, encoding: .utf8)
    return try text.split(separator: "\n").map { try decoder.decode(DecisionLogEntry.self, from: Data($0.utf8)) }
  }
}

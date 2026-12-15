import Foundation

/// Plans that ran through without a repair, keyed by the normalized request and the frontmost
/// app (Phase 7). The same command in the same app then runs without a model call; System 1
/// still checks every step, and a cached plan that fails is dropped.
///
/// Only plans without an `irreversible` step are stored. Kept as JSON next to the settings,
/// at most `capacity` entries, least recently used first out.
public actor PlanCache {
  public struct Key: Hashable, Codable, Sendable {
    public var request: String
    public var bundleId: String

    public init(request: String, bundleId: String?) {
      self.request = Self.normalize(request)
      self.bundleId = bundleId ?? ""
    }

    /// Lowercased, whitespace collapsed, trailing punctuation dropped.
    public static func normalize(_ text: String) -> String {
      let words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
      return String(words.reversed().drop { ".!?,;:… ".contains($0) }.reversed())
    }
  }

  struct Entry: Codable, Sendable {
    var key: Key
    var plan: Plan
    var lastUsed: Date
    var uses: Int
  }

  private let url: URL?
  private let capacity: Int
  private var entries: [Key: Entry] = [:]
  private var loaded = false

  /// `url` nil keeps the cache in memory only (tests).
  public init(url: URL?, capacity: Int = 200) {
    self.url = url
    self.capacity = capacity
  }

  public static var defaultURL: URL { SettingsStore.supportDirectory.appendingPathComponent("plan-cache.json") }

  public static func cacheable(_ plan: Plan) -> Bool {
    !plan.steps.isEmpty && !plan.steps.contains { $0.risk == .irreversible }
  }

  public func plan(for key: Key) -> Plan? {
    load()
    guard var entry = entries[key] else { return nil }
    entry.lastUsed = Date()
    entry.uses += 1
    entries[key] = entry
    save()
    return entry.plan
  }

  public func store(_ plan: Plan, for key: Key) {
    guard Self.cacheable(plan), !key.request.isEmpty else { return }
    load()
    entries[key] = Entry(key: key, plan: plan, lastUsed: Date(), uses: entries[key]?.uses ?? 0)
    if entries.count > capacity {
      let oldest = entries.values.sorted { $0.lastUsed < $1.lastUsed }.prefix(entries.count - capacity)
      for e in oldest { entries[e.key] = nil }
    }
    save()
  }

  public func remove(_ key: Key) {
    load()
    guard entries.removeValue(forKey: key) != nil else { return }
    save()
  }

  public func removeAll() {
    entries = [:]
    loaded = true
    save()
  }

  public var count: Int {
    load()
    return entries.count
  }

  private func load() {
    guard !loaded else { return }
    loaded = true
    guard let url, let data = try? Data(contentsOf: url),
      let list = try? Self.decoder.decode([Entry].self, from: data)
    else { return }
    entries = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, b in a.lastUsed > b.lastUsed ? a : b })
  }

  private static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }()

  private func save() {
    guard let url else { return }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(Array(entries.values).sorted { $0.lastUsed > $1.lastUsed }) else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }
}

/// Requests that name an action the planner must not get wrong (send, delete, pay, …) go to the
/// stronger model directly instead of the fast planner (Phase 7).
public enum RiskyRequest {
  static let stems = [
    "send", "senden", "sende ", "schick", "abschick", "versend", "lösch", "delete", "entfern", "remove",
    "bezahl", "zahl", "pay", "kauf", "buy", "bestell", "order", "überweis", "transfer", "publish",
    "veröffentlich", "post ", "poste", "submit", "einreich", "kündig", "cancel", "leer", "empty trash",
    "papierkorb", "formatier", "überschreib", "overwrite",
  ]

  public static func matches(_ request: String) -> Bool {
    let text = " " + request.lowercased() + " "
    return stems.contains { text.contains($0) }
  }
}

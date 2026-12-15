import Foundation

/// What Reflex learned in earlier tasks: short notes such as "Canvas WU ist die Website
/// canvas.wu.ac.at, nicht die App Canvas". The orchestrator writes a note when a repair fixed a
/// wrong first attempt and the task then succeeded, or when the user asked it to remember
/// something; the most relevant notes go into every planning and repair prompt.
///
/// Kept as JSON next to the settings, at most `capacity` notes, the least recently used go first.
public actor AgentMemory {
  public struct Note: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var text: String
    /// Display name of the app the note came from, if any.
    public var app: String?
    public var created: Date
    public var lastUsed: Date
    public var uses: Int

    public init(text: String, app: String? = nil, created: Date = Date()) {
      self.id = UUID()
      self.text = text
      self.app = app
      self.created = created
      self.lastUsed = created
      self.uses = 0
    }
  }

  private let url: URL?
  private let capacity: Int
  private var notes: [Note] = []
  private var loaded = false

  /// `url` nil keeps the notes in memory only (tests).
  public init(url: URL?, capacity: Int = 150) {
    self.url = url
    self.capacity = capacity
  }

  public static var defaultURL: URL { SettingsStore.supportDirectory.appendingPathComponent("memory.json") }

  /// All notes, newest first.
  public func all() -> [Note] {
    load()
    return notes.sorted { $0.created > $1.created }
  }

  /// Up to `limit` notes for a request: notes that share words with the request or name the
  /// frontmost app first, then the most recently used. Marks them used.
  public func relevant(to request: String, app: String?, limit: Int = 25) -> [String] {
    load()
    guard !notes.isEmpty else { return [] }
    let words = Self.words(request + " " + (app ?? ""))
    let scored = notes.enumerated().map { index, note -> (Int, Int) in
      var score = Self.words(note.text + " " + (note.app ?? "")).intersection(words).count * 2
      if let app, let noteApp = note.app, noteApp.caseInsensitiveCompare(app) == .orderedSame { score += 1 }
      return (index, score)
    }
    let picked = scored.sorted {
      $0.1 != $1.1 ? $0.1 > $1.1 : notes[$0.0].lastUsed > notes[$1.0].lastUsed
    }.prefix(limit)
    let now = Date()
    for (index, score) in picked where score > 0 {
      notes[index].lastUsed = now
      notes[index].uses += 1
    }
    if picked.contains(where: { $0.1 > 0 }) { save() }
    return picked.map { notes[$0.0].text }
  }

  /// Adds a note unless the same text (case and spacing ignored) is already there. Returns
  /// whether it was added.
  @discardableResult
  public func add(_ text: String, app: String? = nil) -> Bool {
    let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard clean.count >= 3 else { return false }
    load()
    let key = Self.normalize(clean)
    if let index = notes.firstIndex(where: { Self.normalize($0.text) == key }) {
      notes[index].lastUsed = Date()
      save()
      return false
    }
    notes.append(Note(text: String(clean.prefix(400)), app: app))
    if notes.count > capacity {
      notes.sort { $0.lastUsed > $1.lastUsed }
      notes.removeLast(notes.count - capacity)
    }
    save()
    return true
  }

  public func remove(id: UUID) {
    load()
    notes.removeAll { $0.id == id }
    save()
  }

  public func removeAll() {
    notes = []
    loaded = true
    save()
  }

  static func normalize(_ text: String) -> String {
    let words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return String(words.reversed().drop { ".!?,;:… ".contains($0) }.reversed())
  }

  /// Lowercased words of three letters or more, for the relevance overlap.
  static func words(_ text: String) -> Set<String> {
    Set(
      text.lowercased()
        .split { !$0.isLetter && !$0.isNumber }
        .filter { $0.count >= 3 }
        .map(String.init))
  }

  private func load() {
    guard !loaded else { return }
    loaded = true
    guard let url, let data = try? Data(contentsOf: url),
      let list = try? Self.decoder.decode([Note].self, from: data)
    else { return }
    notes = list
  }

  private static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }()

  private func save() {
    guard let url else { return }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(notes.sorted { $0.created < $1.created }) else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }
}

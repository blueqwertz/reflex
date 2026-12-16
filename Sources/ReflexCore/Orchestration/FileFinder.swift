import Foundation

/// Finds files a request names through Spotlight (`mdfind -name`), so Jev can offer "open the
/// file …" itself. Before, such requests went to a terminal step whose `find` over the home
/// folder alone took 16 s.
enum FileFinder {
  /// Words that say a file is meant; they are not searched for themselves.
  static let fileWords: Set<String> = [
    "datei", "dateien", "dokument", "dokumente", "buch", "bücher", "skript", "folien", "präsentation",
    "pdf", "word", "excel", "tabelle", "file", "files", "document", "book", "slides", "presentation",
    "spreadsheet", "docx", "pptx", "xlsx",
  ]

  /// The request opens something and says it is a file.
  static func wantsFile(_ request: String) -> Bool {
    guard HandRouting.asksToOpen(request) else { return false }
    let words = Set(request.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    return !words.isDisjoint(with: fileWords) || request.range(of: #"\.[A-Za-z]{2,5}\b"#, options: .regularExpression) != nil
  }

  /// Search words: the request's content words without the file words, longest first.
  static func searchWords(_ request: String) -> [String] {
    Array(HandRouting.keywords(in: request)
      .filter { !fileWords.contains($0) && $0.count >= 3 && $0.allSatisfy { $0.isLetter || $0.isNumber } }
      .sorted { $0.count > $1.count }
      .prefix(3))
  }

  static let separator = "@@reflex-mdfind@@"

  /// One shell line: Spotlight finds names with the longest word, `grep` keeps paths that also
  /// contain the other words. A second section relaxes to the two longest words. Output stays
  /// small (the shell keeps only the head and tail of long output).
  static func command(for words: [String]) -> String {
    func pipeline(_ group: [String]) -> String {
      guard let first = group.first else { return "true" }
      return (["mdfind -name '\(first)' 2>/dev/null"] + group.dropFirst().map { "grep -i -- '\($0)'" } + ["head -15"])
        .joined(separator: " | ")
    }
    var sections = [pipeline(words)]
    if words.count > 2 { sections.append(pipeline(Array(words.prefix(2)))) }
    return sections.joined(separator: "; echo '\(separator)'; ")
  }

  /// Documents from the first section that has any, shortest path first.
  static func rank(output: String, home: String, limit: Int = 3) -> [URL] {
    for section in output.components(separatedBy: separator) {
      var seen = Set<String>()
      let paths = section.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { usable($0, home: home) && seen.insert($0).inserted }
      if !paths.isEmpty {
        return paths.sorted { $0.count < $1.count }.prefix(limit).map { URL(fileURLWithPath: $0) }
      }
    }
    return []
  }

  static func usable(_ path: String, home: String) -> Bool {
    guard path.hasPrefix("/"), !path.isEmpty else { return false }
    let ext = (path as NSString).pathExtension.lowercased()
    guard HandRouting.fileExtensions.contains(ext), !["json", "swift", "html"].contains(ext) else { return false }
    // Inside ~/Library only the synced cloud folders hold the user's documents.
    let library = home + "/Library/"
    if path.hasPrefix(library) {
      return path.hasPrefix(library + "CloudStorage/") || path.hasPrefix(library + "Mobile Documents/")
    }
    return !path.contains("/.") && !path.contains(".app/")
  }

  static func find(request: String, shell: any ShellRunning, home: String) async -> [URL] {
    guard wantsFile(request) else { return [] }
    let words = searchWords(request)
    guard !words.isEmpty else { return [] }
    guard let result = try? await shell.run(command(for: words), directory: home, timeout: .seconds(4)),
          !result.timedOut else { return [] }
    return rank(output: result.output, home: home)
  }
}

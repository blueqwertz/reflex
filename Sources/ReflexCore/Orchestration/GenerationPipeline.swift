import Foundation

/// Helpers for `generate` steps: how `{{name}}` references are read and filled, and which model
/// replies are not text that may be stored for later steps or typed into the user's app.
enum GenerationPipeline {
  /// Why a model reply is not used.
  enum Rejection: Error, Equatable, CustomStringConvertible {
    case empty
    case missingContent

    var description: String {
      switch self {
      case .empty: "the reply is empty"
      case .missingContent: "the reply says there is no content to write from"
      }
    }
  }

  /// The reply trimmed, ready to store, or the reason it must not be stored or typed.
  static func accept(_ written: String) -> Result<String, Rejection> {
    let text = written.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return .failure(.empty) }
    if isMissingContent(text) { return .failure(.missingContent) }
    return .success(text)
  }

  /// Replies that report missing or failed input instead of writing the text. Only short replies
  /// are checked, so a real text is never mistaken for one. Phrases that could be ordinary text
  /// (a reply draft that says "I can't come") only count at the start of the reply.
  static func isMissingContent(_ text: String) -> Bool {
    let folded = fold(text)
    guard folded.count <= maxNoticeLength else { return false }
    let bare = folded.trimmingCharacters(in: noticePunctuation)
    if bareNotices.contains(bare) { return true }
    if noticePrefixes.contains(where: { folded.hasPrefix($0) }) { return true }
    if noticePhrases.contains(where: { folded.contains($0) }) { return true }
    // "leer" (empty) only counts next to a word for the missing material.
    return folded.contains("leer") && materialWords.contains(where: { folded.contains($0) })
  }

  /// Names of the `{{name}}` references in `text`, in order. An unclosed `{{` is not a reference.
  static func placeholders(in text: String) -> [String] {
    var names: [String] = []
    var rest = text[...]
    while let open = rest.range(of: "{{"), let close = rest.range(of: "}}", range: open.upperBound..<rest.endIndex) {
      names.append(rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces))
      rest = rest[close.upperBound...]
    }
    return names
  }

  /// `text` with each `{{name}}` replaced by `value(name)`, in one pass. A value is inserted
  /// literally and never scanned again, so generated text cannot pull in further names.
  static func substitute(_ text: String, _ value: (String) throws -> String) rethrows -> String {
    var output = ""
    var rest = text[...]
    while let open = rest.range(of: "{{"), let close = rest.range(of: "}}", range: open.upperBound..<rest.endIndex) {
      output += rest[..<open.lowerBound]
      let name = rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
      output += try value(name)
      rest = rest[close.upperBound...]
    }
    output += rest
    return output
  }

  /// `text` with no `{{` left in it, so that it can go into a `generate` instruction as plain
  /// words: the app's text, a request, labels read from the screen. Spaces are added inside the
  /// braces ("{{" becomes "{ {"); the words stay the same.
  static func literal(_ text: String) -> String {
    var out = text
    while out.contains("{{") {
      out = out.replacingOccurrences(of: "{{", with: "{ {")
    }
    return out
  }

  // MARK: - Private

  private static let maxNoticeLength = 400

  private static func fold(_ text: String) -> String {
    let lowered = text
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .replacingOccurrences(of: "\u{2013}", with: "-")
    return lowered.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static let noticePunctuation = CharacterSet(charactersIn: "()[]{}<>.-_*\"'`:!…")

  /// Whole replies (after trimming punctuation) that mean "nothing here".
  private static let bareNotices: Set<String> = ["none", "null", "nil", "n/a", "undefined", "keine", "leer", "empty"]

  /// Reply starts (folded) of errors and of refusals about the missing input. Plain "I cannot" or
  /// "sorry" is left out: a reply draft can start that way.
  private static let noticePrefixes = [
    "error", "fehler", "exception", "traceback", "as an ai",
    "i don't have access", "i do not have access", "i can't access", "i cannot access",
    "i could not access", "unable to access",
  ]

  /// Phrases (folded) that name missing material, in German and English.
  private static let noticePhrases = [
    "kein artikelinhalt", "keinen inhalt", "kein inhalt", "keine inhalte", "inhalt fehlt", "text fehlt",
    "artikel fehlt", "keinen artikel", "kein artikel", "keinen text", "kein text", "nichts zum zusammenfassen",
    "nichts zum", "nichts zusammen", "no content", "no article", "no text", "content is missing",
    "nothing to summarize", "nothing to summarise", "nothing to translate", "content is empty",
  ]

  /// Words that make "leer" (empty) a notice about missing material.
  private static let materialWords = ["inhalt", "artikel", "text", "zusammenfass", "content"]
}

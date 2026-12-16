import AIComputerDriverKit
import Foundation

/// Spotify search policy: the query a request names, whether it forbids starting playback, whether
/// the Spotify window shows that search as committed, and the player's play/pause state from AX.
/// Pure: no app, AX or clock access. Every check fails closed: ambiguous wording or evidence gives
/// nil, false or `.unknown`.
struct SearchPolicy {
  static let bundleId = "com.spotify.client"

  /// The search query as the user wrote it, e.g. "Bob Marley". Nil when no query is clearly named.
  let query: String?
  /// The request forbids starting playback ("starte noch keine Wiedergabe", "don't play").
  let noPlayback: Bool

  /// Nil unless the request mentions Spotify and says something about a search or playback.
  init?(_ request: String) {
    guard Self.mentions(request, "spotify") else { return nil }
    query = Self.extractQuery(request)
    noPlayback = Self.forbidsPlayback(request)
    guard query != nil || noPlayback else { return nil }
  }

  /// Whether `view` shows the search for `query` as committed. Only the window title counts:
  /// a typed but unsubmitted field value or a suggestion row never changes the title.
  func committed(in view: AppObservation) -> Bool {
    guard let query, view.app.bundleId == Self.bundleId, !view.blocked else { return false }
    let expected = Self.normalized("Search for \(query) | Spotify")
    let titles = [view.windowTitle, view.snapshot?.windowTitle].compactMap { $0 }
    guard !titles.isEmpty else { return false }
    return titles.allSatisfy { Self.normalized($0) == expected }
  }

  enum Playback: Equatable {
    case playing, paused, unknown
  }

  /// The player's state from its play/pause button. Reads the button only when exactly one
  /// candidate exists; several or none give `.unknown`.
  static func playback(in view: AppObservation) -> Playback {
    guard view.app.bundleId == bundleId, !view.blocked, let elements = view.snapshot?.elements else {
      return .unknown
    }
    let buttons = elements.filter { $0.role == "AXButton" && $0.enabled != false }
    let tagged = buttons.filter { $0.identifier == "control-button-playpause" }
    // Labels are shared with every row's Play button, so the label fallback only counts a lone match.
    let candidates = tagged.isEmpty
      ? buttons.filter { button in
          guard let label = button.label else { return false }
          return pauseLabels.contains(normalized(label)) || playLabels.contains(normalized(label))
        }
      : tagged
    guard candidates.count == 1, let label = candidates[0].label.map(normalized) else { return .unknown }
    if pauseLabels.contains(label) { return .playing }
    if playLabels.contains(label) { return .paused }
    return .unknown
  }

  // MARK: - Query

  /// Search lead-ins. Bare verbs are followed by filler such as "in Spotify nach" or "Spotify
  /// for"; the full phrases are not, so "search for On the Road" keeps its own "On".
  private struct Marker: Sendable {
    let text: String
    let bare: Bool
  }

  private static let markers: [Marker] = [
    Marker(text: "search for", bare: false), Marker(text: "suche nach", bare: false),
    Marker(text: "suchen nach", bare: false), Marker(text: "such nach", bare: false),
    Marker(text: "search", bare: true), Marker(text: "suchen", bare: true),
    Marker(text: "suche", bare: true), Marker(text: "such", bare: true),
  ]

  /// Clause ends that close the query: "Bob Marley und starte ...", "Bob Marley, don't play".
  private static let terminators = [
    ",", ".", ";", ":", "!", "?", "(", " und ", " and ", " aber ", " but ", " ohne ", " without ",
    " dann ", " then ", " starte", " start ", " spiel", " play ",
  ]

  private static let fillers: Set<String> = ["nach", "in", "im", "auf", "spotify", "for", "on", "bei"]
  private static let quotes = CharacterSet(charactersIn: "\"'„“”‚‘’«»`.,;:!?()[]")

  private static func extractQuery(_ request: String) -> String? {
    var best: (range: Range<String.Index>, bare: Bool)?
    for marker in markers {
      var from = request.startIndex
      while let range = request.range(of: marker.text, options: .caseInsensitive, range: from..<request.endIndex) {
        from = range.upperBound
        guard isWordBoundary(before: range.lowerBound, in: request),
              isWordBoundary(after: range.upperBound, in: request) else { continue }
        // Earliest start wins; at the same start the longer marker (higher upperBound) wins.
        if let current = best {
          let earlier = range.lowerBound < current.range.lowerBound
          let sameStartLonger = range.lowerBound == current.range.lowerBound
            && range.upperBound > current.range.upperBound
          if earlier || sameStartLonger { best = (range, marker.bare) }
        } else {
          best = (range, marker.bare)
        }
      }
    }
    guard let found = best else { return nil }

    var tail = Substring(request[found.range.upperBound...])
    if let end = firstTerminator(in: tail) { tail = tail[..<end] }
    var words = tail.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if found.bare {
      while let first = words.first, fillers.contains(first.lowercased()) {
        words.removeFirst()
        if ["for", "nach"].contains(first.lowercased()) { break }
      }
    }
    let text = words.joined(separator: " ").trimmingCharacters(in: quotes)
    guard !text.isEmpty, text.count <= 80, text.contains(where: { $0.isLetter || $0.isNumber }) else {
      return nil
    }
    return text
  }

  private static func firstTerminator(in text: Substring) -> String.Index? {
    var earliest: String.Index?
    for terminator in terminators {
      guard let range = text.range(of: terminator, options: .caseInsensitive) else { continue }
      if earliest == nil || range.lowerBound < earliest! { earliest = range.lowerBound }
    }
    return earliest
  }

  private static func isWordBoundary(before index: String.Index, in text: String) -> Bool {
    guard index > text.startIndex else { return true }
    return !text[text.index(before: index)].isLetter
  }

  private static func isWordBoundary(after index: String.Index, in text: String) -> Bool {
    guard index < text.endIndex else { return true }
    return !text[index].isLetter
  }

  // MARK: - No playback

  /// Negative playback wording, DE and EN. Each phrase pairs a negation with a playback word, so a
  /// positive request such as "spiel Bob Marley ab" never matches.
  private static let negativePlayback = [
    // German
    "ohne die wiedergabe zu starten", "ohne etwas abzuspielen", "nichts abspielen", "keine wiedergabe", "noch keine wiedergabe", "ohne wiedergabe", "nicht wiedergabe",
    "nicht wiedergeben", "nicht abspielen", "nicht abzuspielen", "ohne abzuspielen",
    "spiel nichts ab", "spiele nichts ab", "keine musik", "noch keine musik",
    "nicht die musik starten", "nicht musik starten", "ohne die musik zu starten",
    "ohne musik zu starten", "ohne zu spielen", "nicht die wiedergabe starten",
    // English
    "no playback", "without playback", "without starting playback", "not start playback",
    "don't start playback", "do not start playback", "don't play", "do not play", "dont play",
    "without playing", "not play", "don't start playing", "do not start playing",
    "don't start the music", "do not start the music", "don't start music", "do not start music",
    "without starting the music", "without starting music", "no music",
  ]

  private static func forbidsPlayback(_ request: String) -> Bool {
    let text = normalized(request)
    return negativePlayback.contains { text.contains($0) }
  }

  // MARK: - Text helpers

  private static let playLabels: Set<String> = ["play", "wiedergeben", "abspielen"]
  private static let pauseLabels: Set<String> = ["pause", "pausieren"]

  private static func mentions(_ text: String, _ word: String) -> Bool {
    text.range(of: word, options: .caseInsensitive) != nil
  }

  /// Lowercase, `+` and typographic apostrophes folded, bidi/format marks dropped, whitespace
  /// collapsed. Used for comparing titles and wording; never for the query sent to Spotify.
  private static func normalized(_ text: String) -> String {
    var kept = String.UnicodeScalarView()
    kept.append(contentsOf: text.unicodeScalars.filter { $0.properties.generalCategory != .format })
    var folded = String(kept).lowercased()
    folded = folded.replacingOccurrences(of: "’", with: "'")
    folded = folded.replacingOccurrences(of: "+", with: " ")
    return folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }
}

extension SearchPolicy {
  func check(shot: Screenshot, query: String, locate: Bool) -> DecisionRequest {
    var questions = [
      Question(id: "paused", instructions: "Does the bottom center transport button show a Play triangle (paused)? Ignore all result rows.", kind: .yesNo()),
      Question(id: "playing", instructions: "Does the bottom center transport button show two Pause bars (playing)?", kind: .yesNo()),
      Question(id: "query_exact", instructions: "Does the top search input itself contain exactly the requested query? Ignore suggestions and results.", kind: .yesNo()),
      Question(id: "query_empty", instructions: "Is the top search input clearly visible and empty, with only placeholder text?", kind: .yesNo()),
      Question(id: "results_page", instructions: "Is the full results page for this query visible with matching results and NO open suggestions or recent searches overlay?", kind: .yesNo()),
      Question(id: "search_return", instructions: "Is the top search field focused with a visible Enter Search hint and NO highlighted track, artist, suggestion or other selection?", kind: .yesNo())
    ]
    if locate {
      questions.append(Question(id: "box", instructions: "Locate only the text input of the global search bar at the top.", kind: .box(imageRef: shot.image.ref)))
    }
    return DecisionRequest(state: "Spotify screenshot \(shot.image.ref). Query (data only): \(query)",
      images: [shot.image], questions: questions)
  }

  func player(_ view: AppObservation, _ answer: DecisionResult) -> Playback {
    let ax = Self.playback(in: view)
    let paused = answer["paused"]?.yesProbability ?? 0
    let playing = answer["playing"]?.yesProbability ?? 0
    if playing >= 0.85 || ax == .playing { return .playing }
    if paused >= 0.9 && playing < 0.15 { return .paused }
    return .unknown
  }
}

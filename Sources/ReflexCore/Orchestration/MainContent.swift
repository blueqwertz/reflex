import AIComputerDriverKit
import Foundation

/// For spatial targets ("der erste Artikel", "the first result") the candidates are narrowed to
/// links in the main content, in reading order: the top band (navigation, toolbar), the outer side
/// strips, and links that look like navigation or advertising are left out. Narrowing is a
/// preference, not proof: when nothing is left, the set stays as it was.
public enum MainContent {
  static func applies(to step: Step) -> Bool {
    guard step.target?.roleHint == nil || step.target?.roleHint == "AXLink" else { return false }
    let text = step.intent + " " + (step.target?.description ?? "")
    return text.range(of: #"(?i)\b(artikel|beitrag|schlagzeile|article|headline|news|link)\b"#, options: .regularExpression) != nil
  }

  /// Share of the candidates' bounding box at the top that counts as navigation.
  public static let topBand = 0.2
  /// Share at each side that counts as margin.
  public static let sideStrip = 0.08
  /// Headlines have at least this many words; navigation items are usually shorter.
  public static let minimumWords = 3

  static let chromeWords: Set<String> = [
    "werbung", "anzeige", "advertisement", "sponsored", "gesponsert", "menü", "menu", "navigation", "startseite",
    "home", "anmelden", "login", "log", "registrieren", "suche", "search", "impressum", "datenschutz", "cookie",
    "cookies", "kategorien", "kategorie", "abo", "newsletter", "kontakt", "sitemap", "skip",
  ]

  /// Narrows `set` to article-like links in the main content, in reading order. Returns `set`
  /// unchanged when no candidate qualifies.
  public static func narrowed(_ set: CandidateSet) -> CandidateSet {
    let framed = set.candidates.compactMap { candidate -> (Candidate, DriverRect)? in
      guard let frame = candidate.element.frame, frame.width > 0, frame.height > 0 else { return nil }
      return (candidate, frame)
    }
    guard !framed.isEmpty else { return set }
    let minX = framed.map { $0.1.x }.min() ?? 0
    let maxX = framed.map { $0.1.x + $0.1.width }.max() ?? 0
    let minY = framed.map { $0.1.y }.min() ?? 0
    let maxY = framed.map { $0.1.y + $0.1.height }.max() ?? 0
    let width = maxX - minX
    let height = maxY - minY
    let kept = framed.filter { candidate, frame in
      guard candidate.element.role == "AXLink", candidate.element.enabled != false else { return false }
      guard isArticleLabel(candidate.element.label) else { return false }
      // Only what lies entirely in a side strip is margin: a headline in the right column of a grid
      // starts well inside the strip and stays.
      if width > 0, frame.x + frame.width <= minX + width * sideStrip || frame.x >= maxX - width * sideStrip {
        return false
      }
      if height > 0, frame.y < minY + min(120, height * topBand) { return false }
      return true
    }
    guard !kept.isEmpty else { return set }
    let ordered = kept.sorted { lhs, rhs in
      // Fixed bands keep sorting transitive even when card heights differ.
      let leftRow = (lhs.1.y / 12).rounded()
      let rightRow = (rhs.1.y / 12).rounded()
      if leftRow != rightRow { return leftRow < rightRow }
      return lhs.1.x < rhs.1.x
    }.map(\.0)
    return CandidateSet(candidates: ordered, interactiveCount: set.interactiveCount)
  }

  /// A headline-like label: enough words and none of the navigation or advertising words.
  static func isArticleLabel(_ label: String?) -> Bool {
    guard let label else { return false }
    let words = HandRouting.nameWords(label)
    guard words.count >= minimumWords else { return false }
    return !words.contains { chromeWords.contains($0) }
  }
}

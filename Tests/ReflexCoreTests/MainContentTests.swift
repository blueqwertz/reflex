import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// "der erste Artikel": links of the main content in reading order; navigation, toolbar, side strips,
/// advertising and one- or two-word items are left out. Without any qualifying link the set is kept.
@Suite struct MainContentTests {
  private func candidate(_ index: Int, role: String = "AXLink", label: String?, x: Double, y: Double,
                         w: Double = 200, h: Double = 30, enabled: Bool? = true) -> Candidate {
    let element = DriverElement(index: index, role: role, label: label, enabled: enabled,
      frame: DriverRect(x: x, y: y, width: w, height: h))
    return Candidate(id: "e\(index)", element: element, label: "\(role) '\(label ?? "")'", score: 0)
  }

  /// A news page: toolbar and menu at the top, a sidebar and a headline grid in the middle.
  private var page: CandidateSet {
    CandidateSet(candidates: [
      candidate(1, label: "Startseite", x: 300, y: 20),
      candidate(2, label: "Wirtschaft Politik Sport", x: 400, y: 60),
      candidate(3, label: "G-20-Gipfel offenbart tiefe Risse", x: 120, y: 300),
      candidate(4, label: "Schlagzeile zwei im Raster", x: 420, y: 300),
      candidate(5, label: "Werbung für Konto Angebot heute", x: 120, y: 500),
      candidate(6, label: "Dritte Meldung des Tages", x: 420, y: 520),
      candidate(7, label: "Seitenleiste Eins Zwei Drei", x: 2, y: 400, w: 40),
      candidate(8, label: "Schlagzeile ohne Frame", x: 420, y: 700, w: 0, h: 0, enabled: false),
    ], interactiveCount: 8)
  }

  @Test func articleLinksAreKeptInReadingOrder() {
    let narrowed = MainContent.narrowed(page)
    #expect(narrowed.candidates.map(\.id) == ["e3", "e4", "e6"])
  }

  @Test func nothingQualifyingKeepsTheSet() {
    let navigationOnly = CandidateSet(candidates: [
      candidate(1, label: "Startseite", x: 300, y: 20),
      candidate(2, role: "AXButton", label: "Suche Starten Jetzt", x: 300, y: 300),
    ], interactiveCount: 2)
    #expect(MainContent.narrowed(navigationOnly) == navigationOnly)
  }

  @Test func labelsWithoutFramesAreNotGuessedAt() {
    let element = DriverElement(index: 1, role: "AXLink", label: "Erste Meldung ohne Position")
    let withoutFrame = CandidateSet(candidates: [Candidate(id: "e1", element: element, label: "AXLink", score: 0)], interactiveCount: 1)
    #expect(MainContent.narrowed(withoutFrame) == withoutFrame)
    let mixed = CandidateSet(candidates: page.candidates + withoutFrame.candidates, interactiveCount: 9)
    #expect(MainContent.narrowed(mixed).candidates.map(\.id) == ["e3", "e4", "e6"])
  }

  @Test func articleLabelNeedsWordsAndNoChromeWords() {
    #expect(MainContent.isArticleLabel("G-20-Gipfel offenbart tiefe Risse"))
    #expect(!MainContent.isArticleLabel("Wirtschaft Politik"))
    #expect(!MainContent.isArticleLabel("Anzeige für ein gutes Angebot heute"))
    #expect(!MainContent.isArticleLabel(nil))
  }
}

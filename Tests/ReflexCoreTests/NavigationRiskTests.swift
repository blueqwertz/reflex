import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

/// S2 marks every opening as irreversible. Only positive evidence that does not come from that mark
/// lifts the confirmation: the request names the site (open_url) or System 1 rates a link press as
/// harmless. Risky requests, risky addresses and unclear cases keep the confirmation.
@Suite struct NavigationRiskTests {
  private let request = "öffne orf news und dort den ersten artikel"

  private func openURL(_ url: String) -> Action { Action(kind: .openURL, url: url) }

  // MARK: open_url

  @Test func namedSiteOpensWithoutConfirmation() {
    #expect(NavigationRisk.isReadOnlyURL(openURL("https://orf.at/"), request: request))
    #expect(NavigationRisk.isReadOnlyURL(openURL("https://news.orf.at/"), request: "öffne news.orf.at"))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://www.orf.at/stories/3300000/"), request: request))
  }

  @Test func unnamedHostKeepsConfirmation() {
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.other.example/"), request: request))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.at/?action=confirm"), request: request))
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: nil, jevRisk: 0.01, request: request))
    // The request does not name this host: S2 may have invented it.
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://example.com/"), request: request))
    // A hyphenated look-alike is not the named label.
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf-login.example.com/"), request: request))
    // The top-level domain alone is not a name.
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://at.example.org/"), request: "öffne at"))
  }

  @Test func riskyAddressesKeepConfirmation() {
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.at/login"), request: request))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.at/checkout?cart=1"), request: request))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.at/archiv/report.pdf"), request: request))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://user:pw@orf.at/"), request: request))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("mailto:redaktion@orf.at"), request: "öffne orf"))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("file:///Users/tim/orf.at"), request: "öffne orf"))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("{{hand_url}}"), request: request))
  }

  @Test func riskyRequestKeepsConfirmationEvenForAKnownSite() {
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.at/"), request: "öffne orf und bestelle ein Abo"))
    #expect(!NavigationRisk.isReadOnlyURL(openURL("https://orf.at/"), request: "öffne orf und sende das an Anna"))
  }

  // MARK: press on a link

  @Test func harmlessLinkPressWithIndependentEvidenceNeedsNoConfirmation() {
    #expect(NavigationRisk.isReadOnlyLink(role: "AXLink", label: "G-20-Gipfel offenbart tiefe Risse", jevRisk: 0.02, request: request))
  }

  @Test func linkPressWithoutOrWithHighEvidenceKeepsConfirmation() {
    // No System 1 evidence at all: the mark stands.
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: "Artikel", jevRisk: nil, request: request))
    // Borderline or high risk answers do not count as "clearly harmless".
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: "Artikel", jevRisk: 0.2, request: request))
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: "Artikel", jevRisk: 0.5, request: request))
    // Only links are read-only: a button may submit.
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXButton", label: "Weiter", jevRisk: 0.01, request: request))
  }

  @Test func riskyLabelOrRequestKeepsLinkConfirmation() {
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: "Jetzt bestellen", jevRisk: 0.01, request: request))
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: "Abmelden", jevRisk: 0.01, request: request))
    #expect(!NavigationRisk.isReadOnlyLink(role: "AXLink", label: "Artikel", jevRisk: 0.01, request: "lösche den ersten Artikel"))
  }

  // MARK: which risk a step is confirmed with

  @Test func planRiskIsOnlyLoweredForTheReadOnlyCases() {
    let open = Step(id: "1", intent: "ORF öffnen", action: openURL("https://orf.at/"), postcondition: "orf.at", risk: .irreversible)
    #expect(NavigationRisk.confirmationRisk(of: open, request: request, targetRole: nil, targetLabel: nil, jevRisk: nil) == .none)

    let press = Step(id: "2", intent: "Artikel öffnen", action: .press, target: TargetSpec(description: "Artikel"),
      postcondition: "Ein Artikel ist offen", risk: .irreversible)
    #expect(NavigationRisk.confirmationRisk(of: press, request: request, targetRole: "AXLink", targetLabel: "Schlagzeile Eins Zwei Drei", jevRisk: 0.02) == .none)
    // The plan's mark is kept for every other kind of step, whatever the evidence.
    let typed = Step(id: "3", intent: "Senden", action: .type("Hallo"), postcondition: "Gesendet", risk: .irreversible)
    #expect(NavigationRisk.confirmationRisk(of: typed, request: request, targetRole: "AXTextField", targetLabel: nil, jevRisk: 0) == .irreversible)
    let download = Step(id: "4", intent: "PDF laden", action: openURL("https://orf.at/a.pdf"), postcondition: "Geladen", risk: .irreversible)
    #expect(NavigationRisk.confirmationRisk(of: download, request: request, targetRole: nil, targetLabel: nil, jevRisk: nil) == .irreversible)
  }

  @Test func stepsThatAreNotIrreversibleKeepTheirRisk() {
    let reversible = Step(id: "5", intent: "Ordner", action: openURL("https://orf.at/"), postcondition: "x", risk: .reversible)
    #expect(NavigationRisk.confirmationRisk(of: reversible, request: request, targetRole: nil, targetLabel: nil, jevRisk: nil) == .reversible)
  }
}

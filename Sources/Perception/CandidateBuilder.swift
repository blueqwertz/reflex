import AIComputerDriverKit
import Foundation
import ReflexCore

/// Turns a driver snapshot into the options System 1 chooses from (§6.5).
///
/// Which elements: the rule of agent-desktop (`crates/core/src/tree/roles.rs`,
/// `refs/ref_alloc.rs`): an interactive role, or any advertised action besides the ubiquitous
/// ones (focus, context menu, scroll-to). Disabled elements and elements of our own process are
/// left out. Labels read like `AXButton 'Neue Notiz' · Toolbar · x=812,y=44`, so the model sees
/// role, name, where it sits and where it is on screen.
public struct CandidateBuilder: CandidateBuilding {
  /// agent-desktop `INTERACTIVE_ROLES`, as AX roles (its macOS `ax_role_to_str` mapping).
  public static let interactiveRoles: Set<String> = [
    "AXButton", "AXCell", "AXCheckBox", "AXColorWell", "AXComboBox", "AXPopUpButton", "AXDockItem",
    "AXIncrementor", "AXStepper", "AXLink", "AXMenuButton", "AXMenuItem", "AXMenuBarItem",
    "AXRadioButton", "AXSlider", "AXSwitch", "AXToggle", "AXTab", "AXTextField", "AXTextArea",
    "AXSearchField", "AXSecureTextField", "AXOutlineRow",
  ]

  /// Actions every element may have; they alone do not make an element a candidate.
  static let ubiquitousActions: Set<String> = [
    "ScrollToVisible", "ShowMenu", "ShowAlternateUI", "ShowDefaultUI", "SetFocus", "Raise",
  ]

  /// Container roles worth naming as context, with the word used in the label.
  static let containerNames: [String: String] = [
    "AXToolbar": "Toolbar", "AXSheet": "Sheet", "AXDialog": "Dialog", "AXPopover": "Popover",
    "AXMenu": "Menu", "AXMenuBar": "MenuBar", "AXTable": "Table", "AXOutline": "Outline",
    "AXList": "List", "AXTabGroup": "Tabs", "AXScrollArea": "ScrollArea", "AXSplitGroup": "Split",
    "AXWebArea": "Web", "AXBrowser": "Browser", "AXGrid": "Grid", "AXRadioGroup": "RadioGroup",
    "AXDrawer": "Drawer",
  ]

  /// Text longer than this is shortened in labels.
  public var maxTextLength = 60

  public init() {}

  // MARK: CandidateBuilding

  public func build(from snapshot: DriverSnapshotResult, target: TargetSpec?, excludingPid: Int?, limit: Int)
    -> CandidateSet
  {
    if let own = excludingPid, snapshot.target.pid == own { return CandidateSet(candidates: [], interactiveCount: 0) }
    let byIndex = Dictionary(snapshot.elements.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
    let interactive = snapshot.elements.filter { Self.isCandidate($0) }
    let terms = target.map(Self.searchTerms) ?? []
    var scored = interactive.enumerated().map { order, element in
      (
        order: order,
        candidate: Candidate(
          id: Self.id(for: element), element: element, label: label(for: element, in: byIndex),
          score: Self.score(element, label: element.label, terms: terms, roleHint: target?.roleHint))
      )
    }
    // Best matches first, document order otherwise; then cut to the model's limit.
    scored.sort { a, b in
      a.candidate.score != b.candidate.score ? a.candidate.score > b.candidate.score : a.order < b.order
    }
    let cut = scored.prefix(max(0, limit)).map(\.candidate)
    return CandidateSet(candidates: Array(cut), interactiveCount: interactive.count)
  }

  public func outline(of snapshot: DriverSnapshotResult, excludingPid: Int?, limit: Int) -> [String] {
    if let own = excludingPid, snapshot.target.pid == own { return [] }
    let byIndex = Dictionary(snapshot.elements.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
    var lines: [String] = []
    for element in snapshot.elements where lines.count < limit {
      if Self.isCandidate(element) {
        lines.append("\(Self.id(for: element)): \(label(for: element, in: byIndex))")
      } else if Self.isReadableText(element), let text = Self.text(of: element) {
        lines.append("\(element.role) '\(shorten(text))'")
      }
    }
    return lines
  }

  // MARK: Rules (internal for tests)

  static func id(for element: DriverElement) -> String { "e\(element.index)" }

  static func normalizedAction(_ action: String) -> String {
    action.hasPrefix("AX") ? String(action.dropFirst(2)) : action
  }

  static func isCandidate(_ element: DriverElement) -> Bool {
    if element.enabled == false { return false }
    if interactiveRoles.contains(element.role) { return true }
    return element.actions.contains { !ubiquitousActions.contains(normalizedAction($0)) }
  }

  static func isReadableText(_ element: DriverElement) -> Bool {
    ["AXStaticText", "AXHeading"].contains(element.role)
  }

  /// The element's human-facing name: label, else value, else identifier.
  static func text(of element: DriverElement) -> String? {
    for candidate in [element.label, element.value, element.identifier] {
      if let s = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
    }
    return nil
  }

  func label(for element: DriverElement, in byIndex: [Int: DriverElement]) -> String {
    var head = element.role
    if let subrole = element.subrole, !subrole.isEmpty, subrole != element.role { head += "/\(subrole)" }
    if let name = element.label?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
      head += " '\(shorten(name))'"
    } else if let id = element.identifier, !id.isEmpty {
      head += " #\(shorten(id))"
    }
    if let value = element.value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
      value != element.label
    {
      head += " = '\(shorten(value))\(element.valueTruncated ? "…" : "")'"
    }
    if element.focused == true { head += " (focused)" }
    if let expanded = element.expanded { head += expanded ? " (expanded)" : " (collapsed)" }
    var parts = [head]
    if let context = Self.context(of: element, in: byIndex) { parts.append(context) }
    if let f = element.frame {
      parts.append("x=\(Int((f.x + f.width / 2).rounded())),y=\(Int((f.y + f.height / 2).rounded()))")
    }
    return parts.joined(separator: " · ")
  }

  /// Nearest named container: `Toolbar`, `Sheet 'Sichern'`, `Group 'Seitenleiste'`.
  static func context(of element: DriverElement, in byIndex: [Int: DriverElement]) -> String? {
    var seen: Set<Int> = [element.index]
    var parent = element.parentIndex.flatMap { byIndex[$0] }
    while let p = parent, !seen.contains(p.index) {
      seen.insert(p.index)
      let name = p.label?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      if let word = containerNames[p.role] {
        return name.map { "\(word) '\($0.prefix(40))'" } ?? word
      }
      if p.role == "AXGroup", let name { return "Group '\(name.prefix(40))'" }
      if p.role == "AXWindow" { return nil }
      parent = p.parentIndex.flatMap { byIndex[$0] }
    }
    return nil
  }

  static func searchTerms(_ target: TargetSpec) -> [String] {
    let words = ([target.description] + (target.textHints ?? []))
      .flatMap { $0.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) }
      .map(String.init)
      .filter { $0.count >= 2 }
    // Whole hints count as phrases too.
    let phrases = (target.textHints ?? []).map { $0.lowercased() }.filter { $0.count >= 2 }
    return Array(Set(words + phrases))
  }

  /// Pre-sort score: hint phrases and words found in the element's texts, plus the role hint.
  static func score(_ element: DriverElement, label: String?, terms: [String], roleHint: String?) -> Double {
    var score = 0.0
    let haystack = [element.label, element.value, element.identifier, element.subrole]
      .compactMap { $0?.lowercased() }
      .joined(separator: " ")
    if !haystack.isEmpty {
      for term in terms where haystack.contains(term) {
        score += term.contains(" ") ? 3 : 1
      }
      if let label = element.label?.lowercased(), terms.contains(label) { score += 2 }
    }
    if let roleHint, !roleHint.isEmpty, element.role.caseInsensitiveCompare(roleHint) == .orderedSame { score += 1.5 }
    return score
  }

  private func shorten(_ s: String) -> String {
    let single = s.replacingOccurrences(of: "\n", with: " ")
    return single.count > maxTextLength ? String(single.prefix(maxTextLength - 1)) + "…" : single
  }
}

extension String {
  fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}

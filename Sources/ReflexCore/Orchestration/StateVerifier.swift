import AIComputerDriverKit
import Foundation

/// Checks a step's effect from facts the computer reports (AX values, focus, expanded state, the
/// app in front, the browser's address), before System 1 judges a picture. Only what the facts
/// prove counts: anything else is `unknown` and goes to System 1 as before.
///
/// Runs showed the cost of not doing this: the opened course, the focused page field and the
/// app already in front were judged "not reached" and repaired by System 2.
enum StateVerifier {
  enum Verdict: Equatable {
    /// The effect is there and nothing loads after it: the step is done.
    case met(String)
    /// The effect is there (app or page opened), but content may still load: System 1 only
    /// decides whether to wait; doubts about the postcondition no longer escalate.
    case opened(String)
    case unknown
  }

  static func verify(step: Step, target: ResolvedTarget, before: AppObservation?, after: AppObservation) -> Verdict {
    guard !after.blocked else { return .unknown }
    switch step.action.kind {
    case .openApp:
      guard after.windowId != nil else { return .unknown }
      if let bundle = step.action.bundleId, let shown = after.app.bundleId,
         bundle.caseInsensitiveCompare(shown) == .orderedSame {
        return .opened("\(after.app.displayName) has a window")
      }
      if let name = step.action.appName?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
         let shown = after.app.name, shown.localizedCaseInsensitiveContains(name) || name.localizedCaseInsensitiveContains(shown) {
        return .opened("\(shown) has a window")
      }
      return .unknown
    case .openURL:
      guard let raw = step.action.url, let url = URL(string: raw) else { return .unknown }
      if url.isFileURL {
        let stem = url.deletingPathExtension().lastPathComponent
        let title = after.windowTitle ?? after.snapshot?.windowTitle ?? ""
        guard stem.count >= 3, title.localizedCaseInsensitiveContains(stem) else { return .unknown }
        return .opened("window \(StateComposer.quoted(title)) shows the file")
      }
      guard let host = Self.bareHost(url.host), host.count >= 4 else { return .unknown }
      let address = after.snapshot?.elements.first { element in
        ["AXTextField", "AXComboBox", "AXSearchField"].contains(element.role)
          && (element.value.map { Self.bareHost(URL(string: Self.withScheme($0))?.host) == host } ?? false)
      }
      guard let address else { return .unknown }
      return .opened("address field shows \(StateComposer.quoted(address.value ?? host))")
    case .press:
      guard case .element(_, let element) = target, let now = sameElement(element, in: after.snapshot) else {
        return .unknown
      }
      if let was = element.expanded, let is_ = now.expanded, was != is_ {
        return .met("\(StateComposer.describe(now)) is now \(is_ ? "expanded" : "collapsed")")
      }
      if Self.toggleRoles.contains(element.role), let was = element.value, let is_ = now.value, was != is_ {
        return .met("\(StateComposer.describe(now)) changed from \(StateComposer.quoted(was))")
      }
      // A click into a text field: its result is the focus (Preview's page field, a search box).
      if HandRouting.textInputRoles.contains(element.role), element.focused != true, now.focused == true {
        return .met("\(StateComposer.describe(now)) has the focus")
      }
      return .unknown
    case .type:
      guard !step.expectsResults else { return .unknown }
      guard case .element(_, let element) = target, var text = step.action.text, !text.isEmpty,
            let now = sameElement(element, in: after.snapshot), let value = now.value, !now.valueTruncated
      else { return .unknown }
      // Submitting (⏎) leads somewhere else; its result is for System 1 to see.
      if let last = text.last, last == "\n" || last == "\r" || last == "⏎" { return .unknown }
      text = text.trimmingCharacters(in: .whitespaces)
      guard text.count >= 2, value.contains(text), element.value?.contains(text) != true else { return .unknown }
      return .met("\(element.role) now contains the typed text")
    default:
      return .unknown
    }
  }

  static let toggleRoles: Set<String> = ["AXCheckBox", "AXSwitch", "AXToggle", "AXRadioButton"]

  /// The element in a later snapshot that is the same as `element` from an earlier one: same role
  /// and label (and identifier when it has one), nearest frame.
  static func sameElement(_ element: DriverElement, in snapshot: DriverSnapshotResult?) -> DriverElement? {
    guard let snapshot else { return nil }
    let matches = snapshot.elements.filter { candidate in
      candidate.role == element.role && candidate.label == element.label
        && (element.identifier == nil || candidate.identifier == element.identifier)
    }
    guard matches.count > 1, let frame = element.frame else { return matches.first }
    return matches.min { a, b in distance(a.frame, frame) < distance(b.frame, frame) }
  }

  private static func distance(_ a: DriverRect?, _ b: DriverRect) -> Double {
    guard let a else { return .infinity }
    return abs(a.x - b.x) + abs(a.y - b.y)
  }

  static func bareHost(_ host: String?) -> String? {
    guard var host = host?.lowercased(), !host.isEmpty else { return nil }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    return host
  }

  static func withScheme(_ address: String) -> String {
    let trimmed = address.trimmingCharacters(in: .whitespaces)
    return trimmed.contains("://") ? trimmed : "https://" + trimmed
  }
}

extension Step {
  var expectsResults: Bool {
    let words = postcondition.lowercased()
    return ["suchergebnis", "treffer", "ergebnisliste", "search results", "matching results", "result list", "results page"].contains(where: words.contains)
  }
}

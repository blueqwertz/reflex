import AIComputerDriverKit
import Foundation

/// Evidence for the transition from autocomplete to a full result view, independent of the app.
struct SearchInteraction {
  let query: String
  let app: AppRef
  let window: Int
  var submitted = false

  static func literal(in request: String) -> String? {
    // Extract only a final, single search or media clause. Never invent a field value.
    let pattern = #"(?i)(?:^|[,;]\s*|\b(?:und|and|then|dann)\s+)(?:such(?:e)?(?: nach)?|search(?: for)?|spiel(?:e)?|play)\s+([^,;!?\n]+)$"#
    guard let match = request.range(of: pattern, options: .regularExpression) else { return nil }
    let value = String(request[match])
      .replacingOccurrences(of: #"(?i)^[,;]?\s*(?:(?:und|and|then|dann)\s+)?(?:such(?:e)?(?: nach)?|search(?: for)?|spiel(?:e)?|play)\s+"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"(?i)\s+ab\.?$"#, with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.count <= 100, !value.contains("{{"), !value.contains("⏎"),
          value.range(of: #"(?i)\b(und|and|then|dann|nicht|kein\w*|not|ohne|without)\b"#, options: .regularExpression) == nil else { return nil }
    return value
  }

  /// Jev may already have selected typing into this exact focused field. In that case
  /// use its separately verified verbatim span instead of asking S2 to reproduce it.
  static func acceptsLiteralQuery(probability: Double?, field: DriverElement, approvedTyping: Step?) -> Bool {
    guard let probability, searchField(field), field.enabled != false, !field.valueTruncated,
          (field.value ?? "").isEmpty else { return false }
    guard let approvedTyping else { return probability >= 0.95 }
    guard approvedTyping.action.kind == .type, approvedTyping.risk == .none,
          let label = field.label, HandRouting.namesExactly(label, approvedTyping.target),
          approvedTyping.target?.roleHint == field.role else { return false }
    return probability >= (field.focused == true ? 0.8 : 0.95)
  }

  static func searchField(_ element: DriverElement) -> Bool {
    guard HandRouting.textInputRoles.contains(element.role), element.subrole != "AXSecureTextField" else { return false }
    if element.role == "AXSearchField" || element.subrole == "AXSearchField" { return true }
    let name = (element.label ?? "").lowercased()
    return ["search", "such", "find", "what do you want to", "was möchtest du"].contains(where: name.contains)
  }

  func hasSuggestions(_ view: AppObservation) -> Bool {
    guard view.app.pid == app.pid, view.windowId == window, !view.blocked,
          let field = view.focusedElement, !field.valueTruncated,
          HandRouting.textInputRoles.contains(field.role), field.subrole != "AXSecureTextField",
          field.value?.localizedCaseInsensitiveCompare(query) == .orderedSame else { return false }
    return field.expanded == true || resultButton(view) != nil
  }

  /// A single, query-specific navigation control is safer than Return on a suggested item.
  func resultButton(_ view: AppObservation) -> DriverElement? {
    guard let elements = view.snapshot?.elements, !view.blocked, view.app.pid == app.pid,
          view.windowId == window else { return nil }
    let matches = elements.filter { element in
      guard ["AXButton", "AXLink"].contains(element.role), element.enabled != false,
            element.actions.contains("Press"), let label = element.label?.lowercased() else { return false }
      for prefix in ["view all results for ", "show all results for ", "see all results for ",
                     "alle ergebnisse für ", "alle suchergebnisse für "] where label.hasPrefix(prefix) {
        let term = label.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: " „“”‘’«»\"'"))
        return term == query.lowercased()
      }
      return false
    }
    return matches.count == 1 ? matches.first : nil
  }
}

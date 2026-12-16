import AIComputerDriverKit
import Foundation

/// A draft restriction survives replanning and applies to resolved actions, including Jev's.
struct DraftPolicy {
  let request: String
  let allowsHand: Bool

  init?(_ request: String) {
    var rest = request.lowercased()
    let phrases = [
      "schick aber nicht ab", "schicke aber nicht ab", "schick nicht ab", "schicke nicht ab",
      "nicht abschicken", "nicht verschicken", "nicht absenden", "nicht senden", "nicht versenden",
      "do not send", "don't send", "don’t send", "without sending", "draft only", "nur als entwurf"
    ]
    let explicit = phrases.contains { rest.contains($0) }
    guard explicit || (rest.contains("whatsapp") && (rest.contains("entwurf") || rest.contains("bereite"))) else { return nil }
    for phrase in phrases { rest = rest.replacingOccurrences(of: phrase, with: "") }
    self.request = request
    allowsHand = !RiskyRequest.matches(rest)
  }

  func allows(_ step: Step) -> Bool {
    guard step.risk != .irreversible else { return false }
    switch step.action.kind {
    case .terminal, .key, .menu: return false
    case .openURL:
      guard let url = URL(string: step.action.url ?? "") else { return false }
      return ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
    case .type, .setValue:
      let text = (step.action.kind == .type ? step.action.text : step.action.value) ?? ""
      return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !text.contains("⏎") && text.rangeOfCharacter(from: .controlCharacters) == nil
    default: return true
    }
  }

  static func safePress(_ target: ResolvedTarget) -> Bool {
    guard case .element(_, let element) = target else { return false }
    let label = [element.label, element.identifier].compactMap { $0 }.joined(separator: " ").lowercased()
    return !label.isEmpty && !RiskyRequest.matches(label) &&
      !["absenden", "submit", "abschicken", "versenden", "senden"].contains(where: label.contains)
  }

  /// Visible labels in the strip above the composer. Ignore volatile online status.
  static func headers(_ view: AppObservation) -> [String] {
    guard let elements = view.snapshot?.elements,
          let box = elements.first(where: { $0.identifier == "ChatBar_ComposerTextView" })?.frame,
          let top = elements.first(where: { $0.role == "AXWindow" })?.frame?.y else { return [] }
    return elements.compactMap { element in
      guard let rect = element.frame, rect.x + rect.width > box.x, rect.y < top + 90,
            rect.y >= top, ["AXButton", "AXStaticText", "AXHeading"].contains(element.role),
            let label = element.label ?? element.value, label != "online", !label.isEmpty else { return nil }
      return String(label.prefix(100))
    }
  }

  func composer(_ field: DriverElement, in app: AppRef) -> Bool {
    guard ["AXTextField", "AXTextArea"].contains(field.role), field.subrole != "AXSecureTextField" else { return false }
    if request.localizedCaseInsensitiveContains("whatsapp"), app.bundleId != "net.whatsapp.WhatsApp" { return false }
    if app.bundleId == "net.whatsapp.WhatsApp" {
      return field.identifier == "ChatBar_ComposerTextView"
    }
    return true
  }

  static func matches(_ text: String, field: DriverElement, after: AppObservation) -> Bool {
    guard !after.blocked, let now = StateVerifier.sameElement(field, in: after.snapshot),
          !now.valueTruncated, let actual = now.value else { return false }
    return actual == text
  }
}

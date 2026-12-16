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

  /// Whether a press that would open a WhatsApp chat is unnecessary because that exact chat is
  /// already open. Fails closed: missing, duplicate or conflicting evidence answers false.
  static func alreadyOpen(_ step: Step, in view: AppObservation) -> Bool {
    guard view.app.bundleId == "net.whatsapp.WhatsApp", !view.blocked,
          step.action.kind == .press, step.action.bundleId == nil, step.risk != .irreversible,
          let target = step.target, let snapshot = view.snapshot,
          !snapshot.truncated, snapshot.degradedReason == nil else { return false }
    // Only a plain chat-opening press: no send-like or profile/other-action wording.
    let wording = [step.intent, target.description].joined(separator: " ")
    guard !RiskyRequest.matches(wording), tokens(wording).isDisjoint(with: otherChatActions) else { return false }
    if let role = target.roleHint, !["AXStaticText", "AXRow", "AXCell"].contains(role) { return false }
    // Exactly one requested chat name, compared after removing bidi and format marks.
    let names = Set((target.textHints ?? []).compactMap { normalized($0) })
    guard names.count == 1, let name = names.first,
          let intent = normalized(step.intent),
          ["chat mit \(name) öffnen", "öffne chat mit \(name)", "open chat with \(name)",
           "open \(name) chat"].contains(intent) else { return false }

    let elements = snapshot.elements
    guard let top = elements.first(where: { $0.role == "AXWindow" })?.frame?.y else { return false }
    let composers = elements.filter { $0.identifier == "ChatBar_ComposerTextView" }
    guard composers.count == 1, let composer = composers[0].frame,
          ["AXTextField", "AXTextArea"].contains(composers[0].role),
          composers[0].subrole != "AXSecureTextField" else { return false }

    // Header strip: exactly one visible label names this chat.
    guard headers(view).filter({ normalized($0) == name }).count == 1 else { return false }

    // The message group names this chat, and no other chat.
    let groups = elements.filter { $0.role == "AXGroup" }.compactMap { normalized($0.label) }
      .filter { $0.hasPrefix("messages in chat with ") }
    guard groups == ["messages in chat with " + name] else { return false }

    // Chat list: exactly one row with the name, left of the composer and outside the header strip.
    let rows = elements.filter { element in
      guard normalized(element.label) == name, let rect = element.frame,
            ["AXStaticText", "AXRow", "AXCell", "AXButton"].contains(element.role) else { return false }
      let inHeaderStrip = rect.x + rect.width > composer.x && rect.y < top + 90 && rect.y >= top
      return rect.x + rect.width <= composer.x && !inHeaderStrip
    }
    guard rows.count == 1, target.roleHint.map({ $0 == rows[0].role }) ?? true else { return false }
    return true
  }

  /// Lowercased text with format marks (bidi, zero-width) removed and whitespace collapsed.
  static func normalized(_ text: String?) -> String? {
    guard let text else { return nil }
    var kept = String.UnicodeScalarView()
    kept.append(contentsOf: text.unicodeScalars.filter { $0.properties.generalCategory != .format })
    let joined = String(kept).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    return joined.isEmpty ? nil : joined
  }

  private static func tokens(_ text: String) -> Set<String> {
    Set((normalized(text) ?? "").split(whereSeparator: { !$0.isLetter }).map(String.init))
  }

  /// Words that name a profile, a settings page or any other action than opening the chat.
  private static let otherChatActions: Set<String> = [
    "profil", "profile", "info", "kontaktinfo", "kontaktinfos", "contactinfo", "gruppe", "group", "stumm", "mute", "archiv",
    "archive", "block", "sperr", "lösch", "delete", "anruf", "call", "video", "einstellung", "setting",
    "menü", "menu", "mehr", "more", "melde", "report", "pin", "verlassen", "leave", "suche", "search",
    "favorit", "favorite", "markier", "mark",
  ]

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

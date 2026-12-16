import Foundation

/// Separates read-only navigation from real irreversible steps. System 2 tends to mark every
/// step that opens something as `irreversible`; a plan that merely opens a news site and an
/// article link then asks the user twice. A step is only treated as harmless when there is
/// positive evidence for it that does not come from the plan's own mark: the request itself
/// names the site, or System 1 rates the press as harmless. Anything unclear keeps its
/// confirmation.
public enum NavigationRisk {
  /// System 1's own risk answer must be at most this likely for a press on a link to count as
  /// read-only. Stricter than the general risk threshold on purpose: only a clear "no" counts.
  public static let maxLinkRisk = 0.05

  /// Words that mark a page as acting on the user's account, data or money, or as a download.
  /// Checked in the request, the URL path and query, and the link's label.
  static let riskyMarkers = [
    "login", "log in", "anmeld", "einlogg", "logout", "log out", "abmeld", "sign in", "signin", "sign out",
    "checkout", "kasse", "warenkorb", "cart", "bezahl", "payment", "submit", "senden", "delete",
    "lösch", "order", "bestell", "unsubscribe", "abbestell", "publish", "download", "herunterlad",
    "upload", "hochlad", "kaufen", "buy", "formular", "accept", "approve", "confirm", "bestätig", "remove", "cancel", "send", "reset", "signout", "unsubscribe",
  ]

  /// `open_url` is read-only when it is a plain web page address that the request itself names:
  /// http or https, no credentials, a host whose name the request uses, a page rather than a
  /// download, no risky marker, and the request has none.
  public static func isReadOnlyURL(_ action: Action, request: String) -> Bool {
    guard action.kind == .openURL, let raw = action.url, !raw.contains("{{"),
          let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
          url.user == nil, url.password == nil, let host = url.host?.lowercased(), !host.isEmpty
    else { return false }
    guard !RiskyRequest.matches(request), !mentionsRiskyMarker(request) else { return false }
    guard url.port == nil, url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/",
          !mentionsRiskyMarker(host), HandRouting.asksToOpen(request) else { return false }
    return requestNamesHost(host, request: request)
  }

  /// A press on a link is read-only when the element is a link, System 1 rated the press as
  /// harmless (`jevRisk` present and at most `maxLinkRisk`), the request and the link's label
  /// carry no risky marker.
  public static func isReadOnlyLink(role: String?, label: String?, jevRisk: Double?, request: String) -> Bool {
    guard role == "AXLink", let jevRisk, jevRisk <= maxLinkRisk else { return false }
    guard !RiskyRequest.matches(request), !mentionsRiskyMarker(request) else { return false }
    guard let label, !mentionsRiskyMarker(label), !RiskyRequest.matches(label),
          MainContent.isArticleLabel(label),
          request.range(of: #"(?i)\b(artikel|beitrag|schlagzeile|article|headline|news)\b"#, options: .regularExpression) != nil
    else { return false }
    return true
  }

  /// The risk a step should be confirmed with: `.none` only for the read-only cases above,
  /// otherwise the plan's own mark.
  public static func confirmationRisk(
    of step: Step, request: String, targetRole: String?, targetLabel: String?, jevRisk: Double?
  ) -> Risk {
    guard step.risk == .irreversible else { return step.risk }
    guard !mentionsRiskyMarker(step.intent), !RiskyRequest.matches(step.intent) else { return .irreversible }
    switch step.action.kind {
    case .openURL:
      return isReadOnlyURL(step.action, request: request) ? .none : .irreversible
    case .press:
      return isReadOnlyLink(role: targetRole, label: targetLabel, jevRisk: jevRisk, request: request)
        ? .none : .irreversible
    default:
      return .irreversible
    }
  }

  /// Match the exact domain or its primary name, never an arbitrary subdomain.
  static func requestNamesHost(_ host: String, request: String) -> Bool {
    let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    let labels = bare.components(separatedBy: ".")
    guard labels.count >= 2, !labels.contains("") else { return false }
    let clause = HandRouting.firstClause(request).lowercased()
    let tokens = clause.split { !$0.isLetter && !$0.isNumber && !".-".contains($0) }
    if tokens.contains(Substring(bare)) || tokens.contains(Substring(host)) { return true }
    guard labels.count == 2, labels[0].count >= 3, labels[0].allSatisfy({ $0.isLetter }),
          let name = HandRouting.firstAppName(in: clause)?.lowercased() else { return false }
    return name.split(whereSeparator: { $0.isWhitespace }).first == Substring(labels[0])
  }

  static func mentionsRiskyMarker(_ text: String) -> Bool {
    let haystack = folded(text)
    return riskyMarkers.contains { haystack.contains(folded($0)) }
  }

  static func folded(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }
}

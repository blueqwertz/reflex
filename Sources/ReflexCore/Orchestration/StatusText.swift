import Foundation

/// The short texts of the status pill ("Tätigkeit · Ziel"). German and English.
public struct StatusText: Sendable {
  public let german: Bool

  public init(language: String) {
    german = language.lowercased().hasPrefix("de")
  }

  private func t(_ de: String, _ en: String) -> String { german ? de : en }

  public var composing: String { t("Verfasse…", "Writing…") }
  public var lookingUp: String { t("Schlage nach…", "Looking up…") }
  public var planning: String { t("Plane…", "Planning…") }
  public var rethinking: String { t("Denke neu nach", "Rethinking") }
  public var looking: String { t("Sehe nach", "Looking") }
  public var verifying: String { t("Prüfe Ergebnis…", "Checking result…") }
  public var waiting: String { t("Warte", "Waiting") }
  public var confirm: String { t("Bestätigung nötig", "Needs confirmation") }
  public var done: String { t("Fertig", "Done") }
  public var stuck: String { t("Komme nicht weiter", "Stuck") }
  public func continuePrompt(_ reason: String) -> String {
    t("Komme nicht weiter (\(reason)). Weiter versuchen?", "Stuck (\(reason)). Keep trying?")
  }
  public var remembered: String { t("Gemerkt für nächstes Mal", "Noted for next time") }
  public var stopped: String { t("Gestoppt", "Stopped") }
  public var declined: String { t("Abgebrochen", "Cancelled") }
  public var failed: String { t("Fehler", "Error") }
  public var question: String { t("Rückfrage", "Question") }
  public var aborted: String { t("Aufgabe abgebrochen", "Task aborted") }
  public var terminalTooLong: String { t("Zu viele Befehle", "Too many commands") }
  public var terminalUnavailable: String { t("Terminal nicht verfügbar", "Terminal not available") }
  public func commandPrompt(_ purpose: String, _ command: String, _ reason: String) -> String {
    t("\(purpose) – \(reason). Ausführen?\n$ \(command)", "\(purpose) – \(reason). Run it?\n$ \(command)")
  }
  public func refusedCommand(_ reason: String) -> String { t("Nicht ausgeführt: \(reason)", "Not run: \(reason)") }
  public var noApp: String { t("Keine aktive App gefunden", "No active app found") }
  public var readingCalendar: String { t("Lese Kalender", "Reading Calendar") }
  public var calendarUnreadable: String {
    t("Der angefragte Zeitraum war im Kalender nicht vollständig lesbar.", "The requested time range could not be fully read in Calendar.")
  }

  public func blocked(_ app: AppRef) -> String {
    t("\(app.displayName) steht auf der Sperrliste", "\(app.displayName) is on the block list")
  }

  public func activity(for action: Action) -> String {
    switch action.kind {
    case .openApp: t("Öffne App", "Opening an app")
    case .press: t("Klicke", "Clicking")
    case .type: t("Tippe", "Typing")
    case .delegate: t("Suche Aktion", "Choosing action")
    case .setValue: t("Setze Wert", "Setting value")
    case .key: t("Drücke Tasten", "Pressing keys")
    case .scroll: t("Scrolle", "Scrolling")
    case .menu: t("Wähle Menü", "Choosing menu")
    case .openURL: t("Öffne Link", "Opening link")
    case .wait: waiting
    case .generate: t("Schreibe Text", "Writing text")
    case .show: t("Zeige Antwort", "Showing answer")
    case .terminal: t("Arbeite im Terminal", "Working in the terminal")
    }
  }

  public func target(for step: Step, resolved: ResolvedTarget = .none) -> String {
    if case .element(_, let element) = resolved, let label = element.label, !label.isEmpty { return label }
    switch step.action.kind {
    case .openApp: return step.action.appName ?? step.action.bundleId ?? step.intent
    case .menu: return (step.action.path ?? []).joined(separator: " › ")
    case .key: return step.action.keys ?? step.intent
    case .openURL: return step.action.url ?? step.intent
    default: return step.target?.textHints?.first ?? step.target?.description ?? step.intent
    }
  }

  public func confirmPrompt(_ step: Step) -> String {
    t("\(step.intent)?", "\(step.intent)?")
  }

  public func failure(_ reason: EscalationReason) -> String {
    switch reason {
    case .lowConfidence: t("Ziel nicht sicher erkannt", "Target not recognised with confidence")
    case .ambiguous: t("Ziel nicht eindeutig", "Target ambiguous")
    case .noMatchingElement: t("Ziel nicht gefunden", "Target not found")
    case .preconditionFailed: t("Unerwarteter Zustand vor dem Schritt", "Unexpected state before the step")
    case .loadingTimedOut: t("Oberfläche lädt zu lange", "Interface timed out while loading")
    case .postconditionFailed: t("Schritt hat nicht gewirkt", "Step had no effect")
    case .anomaly: t("Unerwarteter Dialog oder Fehler", "Unexpected dialog or error")
    case .decisionRequested: t("Plan passt nicht mehr", "Plan no longer fits")
    case .actionFailed: t("Aktion nicht ausführbar", "Action could not be performed")
    case .actionOutcomeUnknown: t("Ausgang der Aktion unklar", "Outcome of the action unknown")
    }
  }
}

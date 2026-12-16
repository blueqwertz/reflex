import AIComputerDriverKit
import Foundation
import ReflexCore

/// Plan action → driver primitive (§4, §6.3). AX first: a resolved element gets the semantic AX
/// route (press, set value, insert text, scroll); a point from box grounding falls back to a
/// window-routed pointer event. `open_app`, `open_url` and `wait` are not driver actions.
public enum ActionMapper {
  public enum Failure: Error, Equatable, CustomStringConvertible {
    case notADriverAction(ActionKind)
    case needsTarget(ActionKind)
    case missingField(String)

    public var description: String {
      switch self {
      case .notADriverAction(let k): "\(k.rawValue) is not a driver action"
      case .needsTarget(let k): "\(k.rawValue) needs an element or a point"
      case .missingField(let f): "missing field \(f)"
      }
    }
  }

  /// The element token the driver resolves: `<snapshotId>.e<index>` (Atd's contract).
  public static func token(snapshotId: String, element: DriverElement) -> String {
    "\(snapshotId).e\(element.index)"
  }

  public static func primitive(for action: Action, target: ResolvedTarget) throws -> DriverPrimitive {
    switch action.kind {
    case .openApp, .openURL, .wait, .generate, .show, .terminal, .delegate:
      throw Failure.notADriverAction(action.kind)

    case .press:
      switch target {
      case .element(let snapshotId, let element):
        let id = token(snapshotId: snapshotId, element: element)
        if ["AXTextField", "AXTextArea", "AXSearchField"].contains(element.role),
           !element.actions.contains(where: { $0 == "Press" || $0 == "AXPress" }) {
          if let point = target.centerPoint { return .pointer(point: point, clickCount: 1) }
          if element.settableAttributes.contains(where: { $0 == "Focused" || $0 == "AXFocused" }) {
            return .axFocus(element: id)
          }
        }
        return .axAction(element: id, action: .press)
      case .point, .box:
        return .pointer(point: target.centerPoint!, clickCount: 1)
      case .none:
        throw Failure.needsTarget(.press)
      }

    case .type:
      guard let raw = action.text else { throw Failure.missingField("text") }
      let text = splitSubmit(raw).text
      switch target {
      case .element(let snapshotId, let element):
        return .axInsertText(element: token(snapshotId: snapshotId, element: element), text: text, replaceRange: nil)
      case .point, .box, .none:
        // Typed into whatever has keyboard focus (after a click on the point, see `primitives`).
        return .text(text: text)
      }

    case .setValue:
      guard let value = action.value else { throw Failure.missingField("value") }
      guard case .element(let snapshotId, let element) = target else { throw Failure.needsTarget(.setValue) }
      return .axSetValue(element: token(snapshotId: snapshotId, element: element), value: value)

    case .key:
      guard let keys = action.keys, !keys.isEmpty else { throw Failure.missingField("keys") }
      return .keys(chord: normalizeChord(keys))

    case .menu:
      guard let path = action.path, !path.isEmpty else { throw Failure.missingField("path") }
      return .axMenu(path: path)

    case .scroll:
      let direction = action.direction ?? .down
      switch target {
      case .element(let snapshotId, let element):
        return .axScroll(element: token(snapshotId: snapshotId, element: element), kind: scrollKind(direction))
      case .point, .box:
        let point = target.centerPoint!
        let lines = Double(max(1, action.amount ?? 1)) * 10
        let (dx, dy): (Double, Double) =
          switch direction {
          case .down: (0, -lines)
          case .up: (0, lines)
          case .left: (lines, 0)
          case .right: (-lines, 0)
          case .intoView: (0, 0)
          }
        return .scroll(point: point, deltaX: dx, deltaY: dy)
      case .none:
        return .axScroll(element: nil, kind: scrollKind(direction))
      }
    }
  }

  /// All primitives for one action, in order. Pages > 1 repeat the AX scroll; typing at a point
  /// clicks there first so the text lands in that field.
  ///
  /// `keyEvents`: the app takes AX text only on the surface (Chromium and Electron: the omnibox
  /// shows the text but Enter does nothing, web fields ignore the write), so typing focuses the
  /// element and sends key events instead. A trailing newline in the text means "submit": the
  /// text is typed without it and Return follows as a key press.
  public static func primitives(
    for action: Action, target: ResolvedTarget, keyEvents: Bool = false
  ) throws -> [DriverPrimitive] {
    let main = try primitive(for: action, target: target)
    switch (action.kind, target) {
    case (.scroll, .element), (.scroll, .none):
      return Array(repeating: main, count: min(max(1, action.amount ?? 1), 10))
    case (.type, _):
      let (text, submit) = splitSubmit(action.text ?? "")
      var steps: [DriverPrimitive]
      switch target {
      case .point, .box:
        steps = [.pointer(point: target.centerPoint!, clickCount: 1)] + (text.isEmpty ? [] : [main])
      case .element(let snapshotId, let element) where !keyEvents && isDirectSetDraft(element, text: text):
        // One AX write for a long draft into an empty composer: no keystrokes, so no chunks to
        // deliver (or double-deliver). The event route stays the fallback if AX refuses it.
        steps = [.axSetValue(element: token(snapshotId: snapshotId, element: element), value: text)]
      case .element(let snapshotId, let element) where keyEvents:
        // A click focuses web and CEF fields for real; AX focus alone left Spotify's search
        // field unfocused, so the key events went nowhere.
        let focus: DriverPrimitive =
          if let center = target.centerPoint { .pointer(point: center, clickCount: 1) }
          else { .axFocus(element: token(snapshotId: snapshotId, element: element)) }
        steps = [focus] + (text.isEmpty ? [] : [.text(text: text)])
      default:
        steps = text.isEmpty ? [] : [main]
      }
      if submit { steps.append(.keys(chord: "return")) }
      return steps
    default:
      return [main]
    }
  }

  /// Longer than one driver unicode chunk (64 UTF-16 units, see the driver's KeyboardRecipes): the
  /// event route would need several chunk posts for it.
  static let directSetMinUnits = 65

  /// A long draft that may be written as one AX value: a text input whose snapshot shows it empty
  /// (nil or "", not truncated) and whose `AXValue` is settable. The snapshot can be older than
  /// the write, so a value typed in between is replaced: the orchestrator reads the field back.
  static func isDirectSetDraft(_ element: DriverElement, text: String) -> Bool {
    guard element.identifier == "ChatBar_ComposerTextView", element.role == "AXTextArea" else { return false }
    guard text.utf16.count >= directSetMinUnits else { return false }
    guard element.value == nil || element.value == "", !element.valueTruncated else { return false }
    return element.settableAttributes.contains { $0 == "Value" || $0 == "AXValue" }
  }

  /// Text without its trailing line breaks (and the ⏎ some plans write), and whether there were
  /// any: plans write "query\n" to mean "type and press Return", but AX inserts the newline as a
  /// character, which submits nothing.
  public static func splitSubmit(_ raw: String) -> (text: String, submit: Bool) {
    var text = raw
    var submit = false
    while let last = text.last, last == "\n" || last == "\r" || last == "⏎" || last == "\r\n" {
      text.removeLast()
      submit = true
    }
    return (text, submit)
  }

  /// App URIs take no form encoding: Spotify searched for "Bob+Marley" literally. In
  /// non-web schemes a "+" or a space in the plan's URL means a space, sent as %20.
  public static func normalizedURL(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let colon = trimmed.firstIndex(of: ":") else { return trimmed }
    let scheme = trimmed[..<colon].lowercased()
    if ["http", "https", "file", "mailto"].contains(scheme) { return trimmed }
    return trimmed.replacingOccurrences(of: "+", with: "%20").replacingOccurrences(of: " ", with: "%20")
  }

  /// Apps whose text fields need key events (see `primitives`): Chromium browsers by bundle id;
  /// Electron apps are found by their framework in LiveActuator.
  public static let keyEventBundlePrefixes = [
    "com.google.Chrome", "org.chromium.", "com.brave.Browser", "com.microsoft.edgemac",
    "company.thebrowser.", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
  ]

  /// The event route when the AX route was refused without sending anything: some apps (Chrome
  /// web areas, WhatsApp) take no AX scroll or text insertion. Typing focuses the element (or
  /// clicks it) and sends key events; scrolling sends wheel events at the element or the window's
  /// center. Nil when there is no other route.
  public static func fallback(for action: Action, target: ResolvedTarget, windowFrame: CGRect?) -> [DriverPrimitive]? {
    switch (action.kind, target) {
    case (.type, .element(let snapshotId, let element)):
      guard let raw = action.text else { return nil }
      let (text, submit) = splitSubmit(raw)
      var steps: [DriverPrimitive] =
        if let center = target.centerPoint {
          [.pointer(point: center, clickCount: 1)]
        } else {
          [.axFocus(element: token(snapshotId: snapshotId, element: element))]
        }
      if !text.isEmpty { steps.append(.text(text: text)) }
      if submit { steps.append(.keys(chord: "return")) }
      return steps
    case (.scroll, .element), (.scroll, .none):
      let point =
        target.centerPoint
        ?? windowFrame.map { DriverPoint(x: $0.midX, y: $0.midY) }
      guard let point else { return nil }
      return [try? primitive(for: action, target: .point(point))].compactMap { $0 }
    default:
      return nil
    }
  }

  static func scrollKind(_ direction: ScrollDirection) -> DriverScrollKind {
    switch direction {
    case .down: .pageDown
    case .up: .pageUp
    case .left: .pageLeft
    case .right: .pageRight
    case .intoView: .toVisible
    }
  }

  /// Plans write chords loosely (`Cmd+Shift+S`, `⌘⇧S`, ` Enter `); the driver wants lowercase
  /// names joined by `+` (it accepts cmd/command, option/alt, control/ctrl, return/enter).
  public static func normalizeChord(_ raw: String) -> String {
    let symbols: [Character: String] = ["⌘": "cmd", "⇧": "shift", "⌥": "alt", "⌃": "ctrl"]
    var parts: [String] = []
    var rest = ""
    for ch in raw.trimmingCharacters(in: .whitespaces) {
      if let name = symbols[ch] { parts.append(name) } else { rest.append(ch) }
    }
    parts += rest.split(separator: "+")
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
      .filter { !$0.isEmpty }
    return parts.joined(separator: "+")
  }
}

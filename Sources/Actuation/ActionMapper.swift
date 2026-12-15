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
    case .openApp, .openURL, .wait, .generate, .show:
      throw Failure.notADriverAction(action.kind)

    case .press:
      switch target {
      case .element(let snapshotId, let element):
        return .axAction(element: token(snapshotId: snapshotId, element: element), action: .press)
      case .point(let p):
        return .pointer(point: p, clickCount: 1)
      case .none:
        throw Failure.needsTarget(.press)
      }

    case .type:
      guard let text = action.text else { throw Failure.missingField("text") }
      switch target {
      case .element(let snapshotId, let element):
        return .axInsertText(element: token(snapshotId: snapshotId, element: element), text: text, replaceRange: nil)
      case .point, .none:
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
      case .point(let p):
        let lines = Double(max(1, action.amount ?? 1)) * 10
        let (dx, dy): (Double, Double) =
          switch direction {
          case .down: (0, -lines)
          case .up: (0, lines)
          case .left: (lines, 0)
          case .right: (-lines, 0)
          }
        return .scroll(point: p, deltaX: dx, deltaY: dy)
      case .none:
        return .axScroll(element: nil, kind: scrollKind(direction))
      }
    }
  }

  /// All primitives for one action, in order. Pages > 1 repeat the AX scroll; typing at a point
  /// clicks there first so the text lands in that field.
  public static func primitives(for action: Action, target: ResolvedTarget) throws -> [DriverPrimitive] {
    let main = try primitive(for: action, target: target)
    switch (action.kind, target) {
    case (.scroll, .element), (.scroll, .none):
      return Array(repeating: main, count: min(max(1, action.amount ?? 1), 10))
    case (.type, .point(let p)):
      return [.pointer(point: p, clickCount: 1), main]
    default:
      return [main]
    }
  }

  /// The event route when the AX route was refused without sending anything: some apps (Chrome
  /// web areas, WhatsApp) take no AX scroll or text insertion. Typing focuses the element (or
  /// clicks it) and sends key events; scrolling sends wheel events at the element or the window's
  /// center. Nil when there is no other route.
  public static func fallback(for action: Action, target: ResolvedTarget, windowFrame: CGRect?) -> [DriverPrimitive]? {
    switch (action.kind, target) {
    case (.type, .element(let snapshotId, let element)):
      guard let text = action.text else { return nil }
      if let center = target.centerPoint {
        return [.pointer(point: center, clickCount: 1), .text(text: text)]
      }
      return [.axFocus(element: token(snapshotId: snapshotId, element: element)), .text(text: text)]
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

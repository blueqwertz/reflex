import Foundation
import AIComputerDriverKit
import Testing

@testable import Actuation
@testable import ReflexCore

private let button = DriverElement(index: 17, role: "AXButton", label: "Senden", actions: ["Press"])
private let field = DriverElement(index: 4, role: "AXTextField", settableAttributes: ["Value"])
private let point = DriverPoint(x: 10, y: 20)

@Suite struct ActionMapperTests {
  @Test func pressUsesTheAXActionOnElementsAndThePointerOnPoints() throws {
    #expect(
      try ActionMapper.primitive(for: Action(kind: .press), target: .element(snapshotId: "s3", element: button))
        == .axAction(element: "s3.e17", action: .press))
    #expect(try ActionMapper.primitive(for: Action(kind: .press), target: .point(point)) == .pointer(point: point, clickCount: 1))
    #expect(throws: ActionMapper.Failure.needsTarget(.press)) {
      try ActionMapper.primitive(for: Action(kind: .press), target: .none)
    }
  }

  @Test func typingInsertsIntoTheElementOrTypesAtFocus() throws {
    let action = Action(kind: .type, text: "Hallo")
    #expect(
      try ActionMapper.primitive(for: action, target: .element(snapshotId: "s1", element: field))
        == .axInsertText(element: "s1.e4", text: "Hallo", replaceRange: nil))
    #expect(try ActionMapper.primitives(for: action, target: .none) == [.text(text: "Hallo")])
    #expect(try ActionMapper.primitives(for: action, target: .point(point)) == [.pointer(point: point, clickCount: 1), .text(text: "Hallo")])
  }

  /// Logs 2026-12-16: "wetter morgen Wien\n" landed in Chrome's omnibox as text with a newline
  /// character and Enter never submitted; Google's search field ignored the AX write entirely.
  @Test func trailingNewlineSubmitsAndChromiumGetsKeyEvents() throws {
    let element = ResolvedTarget.element(snapshotId: "s1", element: field)
    let action = Action(kind: .type, text: "wetter morgen Wien\n")
    #expect(
      try ActionMapper.primitives(for: action, target: element)
        == [.axInsertText(element: "s1.e4", text: "wetter morgen Wien", replaceRange: nil), .keys(chord: "return")])
    #expect(
      try ActionMapper.primitives(for: action, target: element, keyEvents: true)
        == [.axFocus(element: "s1.e4"), .text(text: "wetter morgen Wien"), .keys(chord: "return")])
    #expect(try ActionMapper.primitives(for: Action(kind: .type, text: "\n"), target: .none) == [.keys(chord: "return")])
    #expect(ActionMapper.splitSubmit("a⏎") == ("a", true))
    #expect(ActionMapper.splitSubmit("a\nb") == ("a\nb", false))
  }

  @Test func appURIsSendSpacesAsPercent20() {
    #expect(ActionMapper.normalizedURL("spotify:search:Bob+Marley") == "spotify:search:Bob%20Marley")
    #expect(ActionMapper.normalizedURL("spotify:search:Bob Marley") == "spotify:search:Bob%20Marley")
    #expect(ActionMapper.normalizedURL("https://google.com/search?q=a+b") == "https://google.com/search?q=a+b")
  }

  @Test func setValueNeedsAnElement() throws {
    #expect(
      try ActionMapper.primitive(for: Action(kind: .setValue, value: "42"), target: .element(snapshotId: "s1", element: field))
        == .axSetValue(element: "s1.e4", value: "42"))
    #expect(throws: ActionMapper.Failure.needsTarget(.setValue)) {
      try ActionMapper.primitive(for: Action(kind: .setValue, value: "42"), target: .point(point))
    }
  }

  @Test func keysMenusAndScrolling() throws {
    #expect(try ActionMapper.primitive(for: Action(kind: .key, keys: "Cmd+Shift+S"), target: .none) == .keys(chord: "cmd+shift+s"))
    #expect(try ActionMapper.primitive(for: Action(kind: .menu, path: ["Ablage", "Neue Notiz"]), target: .none) == .axMenu(path: ["Ablage", "Neue Notiz"]))
    #expect(
      try ActionMapper.primitives(for: Action(kind: .scroll, direction: .up, amount: 3), target: .none)
        == Array(repeating: .axScroll(element: nil, kind: .pageUp), count: 3))
    #expect(
      try ActionMapper.primitive(for: Action(kind: .scroll, direction: .down, amount: 2), target: .point(point))
        == .scroll(point: point, deltaX: 0, deltaY: -20))
  }

  @Test func systemActionsAreNotDriverActions() {
    for kind in [ActionKind.openApp, .openURL, .wait] {
      #expect(throws: ActionMapper.Failure.notADriverAction(kind)) {
        try ActionMapper.primitive(for: Action(kind: kind), target: .none)
      }
    }
  }

  @Test func chordNormalization() {
    #expect(ActionMapper.normalizeChord("⌘⇧N") == "cmd+shift+n")
    #expect(ActionMapper.normalizeChord(" Cmd + Return ") == "cmd+return")
    #expect(ActionMapper.normalizeChord("escape") == "escape")
  }

  /// AX refused (WhatsApp text, Chrome scroll): the event route clicks and types, or scrolls by
  /// wheel at the element or the window's center.
  @Test func fallbackUsesEvents() throws {
    let box = DriverElement(index: 9, role: "AXTextArea", frame: DriverRect(x: 100, y: 500, width: 200, height: 40))
    let typed = ActionMapper.fallback(
      for: Action(kind: .type, text: "Hi"), target: .element(snapshotId: "s", element: box), windowFrame: nil)
    #expect(typed == [.pointer(point: DriverPoint(x: 200, y: 520), clickCount: 1), .text(text: "Hi")])
    let noFrame = ActionMapper.fallback(
      for: Action(kind: .type, text: "Hi"), target: .element(snapshotId: "s", element: field), windowFrame: nil)
    #expect(noFrame == [.axFocus(element: "s.e4"), .text(text: "Hi")])
    let scrolled = ActionMapper.fallback(
      for: Action(kind: .scroll, direction: .down), target: .none, windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600))
    #expect(scrolled == [.scroll(point: DriverPoint(x: 400, y: 300), deltaX: 0, deltaY: -10)])
    #expect(ActionMapper.fallback(for: Action(kind: .press), target: .none, windowFrame: nil) == nil)
  }
}

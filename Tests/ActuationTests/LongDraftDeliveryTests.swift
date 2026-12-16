import AIComputerDriverKit
import Foundation
import Testing

@testable import Actuation
@testable import ReflexCore

/// Long draft text (WhatsApp composer): one delivery per text, never one event per 64-unit chunk
/// sent twice. The driver side (chunk posting) is vendored and has no test target here; these
/// tests pin the host's choice of route.
@Suite struct LongDraftDeliveryTests {
  private static let longText = String(repeating: "Hallo Welt, das ist ein Entwurf. ", count: 4)  // > 64 units
  private static let composer = DriverElement(
    index: 12, role: "AXTextArea", identifier: "ChatBar_ComposerTextView", label: "Nachricht", settableAttributes: ["Value"])

  @Test func emptyComposerGetsOneAXValueWrite() throws {
    let text = Self.longText
    #expect(text.utf16.count > ActionMapper.directSetMinUnits)
    let steps = try ActionMapper.primitives(
      for: Action(kind: .type, text: text), target: .element(snapshotId: "s9", element: Self.composer))
    #expect(steps == [.axSetValue(element: "s9.e12", value: text)])
  }

  @Test func nilOrEmptyValueBothCount() {
    #expect(ActionMapper.isDirectSetDraft(Self.composer, text: Self.longText))
    var empty = Self.composer
    empty.value = ""
    #expect(ActionMapper.isDirectSetDraft(empty, text: Self.longText))
  }

  @Test func nonEmptyOrTruncatedComposerKeepsInsertRoute() throws {
    var filled = Self.composer
    filled.value = "schon etwas getippt"
    #expect(!ActionMapper.isDirectSetDraft(filled, text: Self.longText))
    var truncated = Self.composer
    truncated.valueTruncated = true
    #expect(!ActionMapper.isDirectSetDraft(truncated, text: Self.longText))
    let steps = try ActionMapper.primitives(
      for: Action(kind: .type, text: Self.longText), target: .element(snapshotId: "s9", element: filled))
    #expect(steps.count == 1)
    if case .axInsertText = steps[0] {} else { Issue.record("expected axInsertText, got \(steps[0])") }
  }

  @Test func notSettableOrNotComposerKeepsInsertRoute() {
    let readOnly = DriverElement(index: 3, role: "AXTextArea")
    #expect(!ActionMapper.isDirectSetDraft(readOnly, text: Self.longText))
    let label = DriverElement(index: 4, role: "AXStaticText", settableAttributes: ["Value"])
    #expect(!ActionMapper.isDirectSetDraft(label, text: Self.longText))
  }

  @Test func shortTextKeepsInsertRoute() throws {
    let short = "Kurz"
    #expect(!ActionMapper.isDirectSetDraft(Self.composer, text: short))
    #expect(
      try ActionMapper.primitives(
        for: Action(kind: .type, text: short), target: .element(snapshotId: "s9", element: Self.composer))
        == [.axInsertText(element: "s9.e12", text: short, replaceRange: nil)])
  }

  @Test func chromiumKeyEventsNeverGetTheDirectWrite() throws {
    let steps = try ActionMapper.primitives(
      for: Action(kind: .type, text: Self.longText), target: .element(snapshotId: "s9", element: Self.composer),
      keyEvents: true)
    #expect(steps.count == 2)
    if case .axFocus = steps[0] {} else { Issue.record("expected axFocus first, got \(steps[0])") }
    if case .text = steps[1] {} else { Issue.record("expected text second, got \(steps[1])") }
  }

  /// A trailing newline still means submit: the text is written once, then Return follows.
  @Test func submitFollowsTheSingleWrite() throws {
    let steps = try ActionMapper.primitives(
      for: Action(kind: .type, text: Self.longText + "\n"),
      target: .element(snapshotId: "s9", element: Self.composer))
    #expect(steps == [.axSetValue(element: "s9.e12", value: Self.longText), .keys(chord: "return")])
  }

  /// When AX refuses the write, the event fallback types the full text once (no duplicate
  /// insert-then-type), clicking the composer first.
  @Test func refusedWriteFallsBackToOneEventTyping() {
    let box = DriverElement(
      index: 12, role: "AXTextArea", frame: DriverRect(x: 100, y: 500, width: 200, height: 40),
      settableAttributes: ["Value"])
    let fallback = ActionMapper.fallback(
      for: Action(kind: .type, text: Self.longText), target: .element(snapshotId: "s9", element: box),
      windowFrame: nil)
    #expect(fallback == [.pointer(point: DriverPoint(x: 200, y: 520), clickCount: 1), .text(text: Self.longText)])
  }

  @Test func chunkLimitMatchesDriverBoundary() {
    // The driver posts unicode in chunks of at most 64 UTF-16 units; the direct-write threshold
    // is one unit above, so anything the event route would have split goes through AX instead.
    #expect(ActionMapper.directSetMinUnits == 65)
  }
}

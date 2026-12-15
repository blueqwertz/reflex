import AIComputerDriverKit
import Testing

@testable import Perception
@testable import ReflexCore

/// A Notes-like window: toolbar with buttons, a sidebar list, a text area, static texts.
private func notesSnapshot(pid: Int = 400) -> DriverSnapshotResult {
  let e: [DriverElement] = [
    DriverElement(index: 0, role: "AXWindow", label: "Notizen"),
    DriverElement(index: 1, parentIndex: 0, role: "AXToolbar"),
    DriverElement(
      index: 2, parentIndex: 1, role: "AXButton", label: "Neue Notiz",
      frame: DriverRect(x: 800, y: 32, width: 24, height: 24), actions: ["Press"]),
    DriverElement(
      index: 3, parentIndex: 1, role: "AXButton", label: "Löschen", enabled: false,
      frame: DriverRect(x: 760, y: 32, width: 24, height: 24), actions: ["Press"]),
    DriverElement(index: 4, parentIndex: 0, role: "AXGroup", label: "Seitenleiste"),
    DriverElement(
      index: 5, parentIndex: 4, role: "AXStaticText", value: "iCloud",
      frame: DriverRect(x: 20, y: 80, width: 100, height: 18)),
    DriverElement(
      index: 6, parentIndex: 4, role: "AXOutlineRow", label: "Einkauf",
      frame: DriverRect(x: 20, y: 100, width: 200, height: 22), actions: ["ShowMenu"]),
    DriverElement(
      index: 7, parentIndex: 0, role: "AXTextArea", value: "Milch\nBrot", focused: true,
      frame: DriverRect(x: 300, y: 80, width: 600, height: 500), actions: ["ShowMenu"],
      settableAttributes: ["Value"]),
    // Only ubiquitous actions, not an interactive role: not a candidate.
    DriverElement(
      index: 8, parentIndex: 0, role: "AXImage", label: "Logo",
      frame: DriverRect(x: 0, y: 0, width: 10, height: 10), actions: ["ScrollToVisible", "AXShowMenu"]),
    // Unknown role with a primary action (legacy AX prefix): a candidate.
    DriverElement(
      index: 9, parentIndex: 0, role: "AXGenericElement", label: "Teilen",
      frame: DriverRect(x: 860, y: 32, width: 24, height: 24), actions: ["AXPress"]),
  ]
  return DriverSnapshotResult(
    snapshotId: "s7", target: DriverTarget(pid: pid, windowId: 11), windowTitle: "Notizen", elements: e)
}

@Suite struct CandidateBuilderTests {
  let builder = CandidateBuilder()

  @Test func picksInteractiveEnabledElements() {
    let set = builder.build(from: notesSnapshot(), target: nil, excludingPid: 1, limit: 255)
    #expect(set.candidates.map(\.id) == ["e2", "e6", "e7", "e9"])
    #expect(set.interactiveCount == 4)
  }

  @Test func labelsCarryRoleNameContextAndCenter() {
    let set = builder.build(from: notesSnapshot(), target: nil, excludingPid: nil, limit: 255)
    #expect(set.candidate("e2")?.label == "AXButton 'Neue Notiz' · Toolbar · x=812,y=44")
    #expect(set.candidate("e6")?.label == "AXOutlineRow 'Einkauf' · Group 'Seitenleiste' · x=120,y=111")
    #expect(set.candidate("e7")?.label == "AXTextArea = 'Milch Brot' (focused) · x=600,y=330")
  }

  @Test func ownProcessYieldsNothing() {
    let set = builder.build(from: notesSnapshot(pid: 99), target: nil, excludingPid: 99, limit: 255)
    #expect(set.candidates.isEmpty)
    #expect(builder.outline(of: notesSnapshot(pid: 99), excludingPid: 99, limit: 10).isEmpty)
  }

  @Test func targetHintsSortBestMatchFirst() {
    let target = TargetSpec(description: "Knopf zum Teilen", roleHint: "AXButton", textHints: ["Teilen"])
    let set = builder.build(from: notesSnapshot(), target: target, excludingPid: nil, limit: 255)
    #expect(set.candidates.first?.id == "e9")
    // Role hint alone ranks the other button above rows and text.
    #expect(set.candidates[1].id == "e2")
  }

  @Test func limitCutsAfterSorting() {
    let target = TargetSpec(description: "Einkauf", textHints: ["Einkauf"])
    let set = builder.build(from: notesSnapshot(), target: target, excludingPid: nil, limit: 1)
    #expect(set.candidates.map(\.id) == ["e6"])
    #expect(set.interactiveCount == 4)
  }

  @Test func neverMoreThanTheLimitOnLargeTrees() {
    var elements = [DriverElement(index: 0, role: "AXWindow")]
    for i in 1...600 {
      elements.append(
        DriverElement(index: i, parentIndex: 0, role: "AXButton", label: "B\(i)", actions: ["Press"]))
    }
    let snapshot = DriverSnapshotResult(
      snapshotId: "s1", target: DriverTarget(pid: 5, windowId: 1), elements: elements)
    let set = builder.build(from: snapshot, target: nil, excludingPid: nil, limit: 255)
    #expect(set.candidates.count == 255)
    #expect(set.interactiveCount == 600)
    #expect(set.candidates.first?.id == "e1")
  }

  @Test func outlineMixesCandidatesAndTexts() {
    let lines = builder.outline(of: notesSnapshot(), excludingPid: nil, limit: 3)
    #expect(lines == [
      "e2: AXButton 'Neue Notiz' · Toolbar · x=812,y=44",
      "AXStaticText 'iCloud'",
      "e6: AXOutlineRow 'Einkauf' · Group 'Seitenleiste' · x=120,y=111",
    ])
  }

  @Test func longTextsAreShortened() {
    let long = String(repeating: "a", count: 200)
    let el = DriverElement(index: 1, role: "AXButton", label: long, actions: ["Press"])
    let snapshot = DriverSnapshotResult(snapshotId: "s", target: DriverTarget(pid: 1, windowId: 1), elements: [el])
    let label = builder.build(from: snapshot, target: nil, excludingPid: nil, limit: 5).candidates[0].label
    #expect(label.count < 80)
    #expect(label.hasSuffix("…'"))
  }
}

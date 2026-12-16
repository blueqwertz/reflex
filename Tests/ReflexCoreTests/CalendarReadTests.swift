import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

struct CalendarReadTests {
  private let request = "Morgen 2h freien Slot finden"
  private let answer = "Morgen ist von 12:00 bis 14:00 Uhr ein Slot frei."

  @Test func findsTwoHourSlotFromAnOpenBackgroundWeekWithoutPlanningOrNavigation() async throws {
    #expect(CalendarRead.looksLikeAvailabilityRequest(request))
    let fixture = await setup(viewports: ["Week · Thursday · 08:00–18:00"])
    await fixture.reader.set(calendarReplies: [CalendarReadReply(next: .answer, text: answer)])

    let result = await fixture.orchestrator.run(request: request)

    #expect(result.outcome == .succeeded)
    #expect(result.answer == answer)
    #expect(result.stats.reasoningCalls == 1)
    #expect(await fixture.actuator.commands.isEmpty)
    #expect(await fixture.reader.planContexts.isEmpty)
    #expect(await fixture.reader.repairRequests.isEmpty)
    #expect(await fixture.presenter.answers == [answer])
    let input = try #require(await fixture.reader.calendarRequests.first)
    #expect(input.request == request)
    #expect(input.content == ["Week · Thursday · 08:00–18:00"])
    #expect(input.screenshot == CalendarPerceiver.image)
  }

  @Test func scrollsTheCurrentViewOnlyAfterTheModelRequestsMoreHours() async throws {
    let fixture = await setup(viewports: ["Week · Thursday · 06:00–10:00", "Week · Thursday · 10:00–18:00"])
    let coverage = "Thursday covered from 06:00 to 10:00."
    await fixture.reader.set(calendarReplies: [
      CalendarReadReply(next: .scrollDown, text: coverage),
      CalendarReadReply(next: .answer, text: answer),
    ])

    let result = await fixture.orchestrator.run(request: request)

    #expect(result.answer == answer)
    let commands = await fixture.actuator.commands
    #expect(commands.map(\.action) == [Action(kind: .scroll, direction: .down)])
    #expect(commands.first?.app == CalendarPerceiver.app)
    #expect(commands.first?.windowId == 51)
    let observations = await fixture.reader.calendarRequests
    #expect(observations.last?.content == ["Week · Thursday · 10:00–18:00"])
    #expect(observations.last?.earlierObservations == [coverage])
  }

  @Test func asksThePlannerWhenJevSaysTheRequestChangesTheCalendar() async throws {
    let fixture = await setup(viewports: [], probability: 0.03)
    _ = await fixture.orchestrator.run(request: "Trag morgen einen Termin ein")

    #expect(await fixture.reader.calendarRequests.isEmpty)
    #expect(await fixture.reader.planContexts.count == 1)
  }

  @Test func resolvesAnExactDayFromTheSidebarMonth() {
    let date = DriverElement(index: 2, parentIndex: 1, role: "AXStaticText", label: "Thursday", value: "17")
    let snapshot = DriverSnapshotResult(
      snapshotId: "week", target: DriverTarget(pid: 51, windowId: 51), windowTitle: "Calendar",
      elements: [
        DriverElement(index: 0, role: "AXGrid", label: "December 2026"),
        DriverElement(index: 1, parentIndex: 0, role: "AXRow"),
        date,
        DriverElement(index: 3, role: "AXStaticText", label: "Thursday", value: "17"),
      ])
    #expect(CalendarRead.dateTarget("2026-12-17", in: snapshot) == .element(snapshotId: "week", element: date))
    #expect(CalendarRead.dateTarget("2026-11-17", in: snapshot) == nil)
  }

  private func setup(viewports: [String], probability: Double = 0.98) async -> (
    orchestrator: Orchestrator, reader: FakeReasoning, actuator: FakeActuator, presenter: RecordingPresenter
  ) {
    let decision = ScriptedDecision()
    await decision.set(readCalendar: probability)
    let reader = FakeReasoning()
    let actuator = FakeActuator()
    let presenter = RecordingPresenter()
    let orchestrator = Orchestrator(
      dependencies: .init(
        perceiver: CalendarPerceiver(viewports), candidates: SimpleCandidates(), actuator: actuator,
        decision: decision, reasoning: reader, presenter: presenter),
      settings: ReflexSettings(sendScreenshots: true),
      sleep: { _ in })
    return (orchestrator, reader, actuator, presenter)
  }
}

private actor CalendarPerceiver: Perceiver {
  static let app = AppRef(pid: 51, bundleId: CalendarRead.bundleID, name: "Calendar")
  static let image = ImageAsset(ref: "week", data: Data([1]), format: .jpeg, pixelWidth: 800, pixelHeight: 600)
  private var viewports: [String]

  init(_ viewports: [String]) { self.viewports = viewports }

  func frontmostApp() async -> AppRef? { notesApp }
  func runningAppNames() async -> [String] { ["Notizen", "Calendar"] }
  func runningApp(bundleId: String) async -> AppRef? { bundleId == CalendarRead.bundleID ? Self.app : nil }

  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    guard app == Self.app, !viewports.isEmpty else { return AppObservation(app: app) }
    let content = viewports.removeFirst()
    let snapshot = DriverSnapshotResult(
      snapshotId: "week", target: DriverTarget(pid: app.pid, windowId: 51), windowTitle: "Calendar",
      elements: [DriverElement(index: 0, role: "AXStaticText", value: content)])
    let screenshot = Screenshot(image: Self.image, frame: DriverRect(x: 0, y: 0, width: 800, height: 600))
    return AppObservation(app: app, windowId: 51, snapshot: snapshot, screenshot: includeScreenshot ? screenshot : nil)
  }
}

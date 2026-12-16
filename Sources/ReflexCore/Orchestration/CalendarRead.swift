import AIComputerDriverKit
import Foundation

/// Calendar questions go through the local task route, where Jev checks that they only need a read.
public enum CalendarRead {
  public static let bundleID = "com.apple.iCal"
  static let questionID = "readCalendar"

  public static func mayNeedCalendar(_ request: String) -> Bool {
    request.lowercased().range(
      of: #"\b(kalender\w*|calendar\w*|termine?[ns]?|zeitfenster\w*|slots?|availability|frei[ehrs]*\s+zeit|free\s+time)\b"#,
      options: .regularExpression) != nil
  }

  public static func looksLikeAvailabilityRequest(_ request: String) -> Bool {
    request.lowercased().range(
      of: #"\b(frei\w*\s+(?:slot|termin|zeitfenster)|(?:slot|zeitfenster)\s+\S*\s*frei|free\s+slot)\b"#,
      options: .regularExpression) != nil
  }

  static func applies(to request: String, earlier: [String], decision: any DecisionModel) async throws -> Bool {
    let state = (earlier.suffix(2) + ["Current request: \(request)"]).joined(separator: "\n")
    let input = DecisionRequest(
      state: state,
      questions: [Question(
        id: questionID,
        instructions: """
          Does the current request only ask to read the user's Apple Calendar and report the result
          (including finding or suggesting free time, e.g. "Morgen 2h freien Slot finden")?
          Answer no for other apps, general questions, requests to open or change the view,
          any request to book, edit or cancel an event, or anything else that must be done with the result.
          """,
        kind: .yesNo())])
    return (try await decision.decide(input)[questionID]?.yesProbability ?? 0) >= 0.9
  }

  /// Calendar's sidebar exposes its month as an AXGrid, with weekday labels and day numbers.
  static func dateTarget(_ isoDate: String, in snapshot: DriverSnapshotResult?) -> ResolvedTarget? {
    guard let snapshot, !isoDate.isEmpty else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd"
    guard let date = formatter.date(from: isoDate), formatter.string(from: date) == isoDate else { return nil }
    formatter.dateFormat = "d"
    let day = formatter.string(from: date)
    let locales = [Locale.current, Locale(identifier: "en"), Locale(identifier: "de")]
    var monthNames: Set<String> = []
    var weekdays: Set<String> = []
    for locale in locales {
      formatter.locale = locale
      formatter.dateFormat = "LLLL yyyy"
      monthNames.insert(formatter.string(from: date))
      formatter.dateFormat = "EEEE"
      weekdays.insert(formatter.string(from: date))
    }
    let byIndex = Dictionary(snapshot.elements.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
    let matches = snapshot.elements.filter { element in
      guard element.role == "AXStaticText", element.value == day,
        let label = element.label, weekdays.contains(label)
      else { return false }
      var parent = element.parentIndex
      for _ in 0..<4 {
        guard let index = parent, let ancestor = byIndex[index] else { break }
        if ancestor.role == "AXGrid", let month = ancestor.label { return monthNames.contains(month) }
        parent = ancestor.parentIndex
      }
      return false
    }
    guard matches.count == 1, let element = matches.first else { return nil }
    return .element(snapshotId: snapshot.snapshotId, element: element)
  }
}

public struct CalendarReadRequest: Sendable, Equatable {
  public var request: String
  public var earlier: [String]
  public var now: Date
  public var timezone: String
  public var locale: String
  public var windowTitle: String?
  public var content: [String]
  public var screenshot: ImageAsset?
  public var earlierObservations: [String]

  public init(
    request: String, earlier: [String] = [], now: Date = Date(), timezone: String = TimeZone.current.identifier,
    locale: String = "de", windowTitle: String? = nil, content: [String] = [], screenshot: ImageAsset? = nil,
    earlierObservations: [String] = []
  ) {
    self.request = request
    self.earlier = earlier
    self.now = now
    self.timezone = timezone
    self.locale = locale
    self.windowTitle = windowTitle
    self.content = content
    self.screenshot = screenshot
    self.earlierObservations = earlierObservations
  }
}

/// The reading model only controls navigation of the Calendar view.
public struct CalendarReadReply: Codable, Sendable, Equatable {
  public enum Next: String, Codable, Sendable, CaseIterable {
    case answer, unavailable, scrollUp, scrollDown, earlier, later, week, today
  }

  public var next: Next
  /// Final answer or a brief record of the dates and time ranges actually covered so far.
  public var text: String
  /// ISO local date to select when the requested day is outside the current view.
  public var date: String?

  public init(next: Next, text: String, date: String? = nil) {
    self.next = next
    self.text = text
    self.date = date
  }
}

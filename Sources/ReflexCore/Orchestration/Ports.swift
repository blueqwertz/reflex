import AIComputerDriverKit
import Foundation

// The orchestrator talks to the outside world only through these ports. The app wires the real
// implementations (Perception, Actuation, OverlayUI); tests use fakes.

public struct AppRef: Codable, Sendable, Equatable {
  public var pid: Int
  public var bundleId: String?
  public var name: String?

  public init(pid: Int, bundleId: String? = nil, name: String? = nil) {
    self.pid = pid
    self.bundleId = bundleId
    self.name = name
  }

  public var displayName: String { name ?? bundleId ?? "pid \(pid)" }
}

/// A screenshot of the target window, scaled for the decision model.
public struct Screenshot: Sendable, Equatable {
  public var image: ImageAsset
  /// The captured area in global top-left screen points.
  public var frame: DriverRect

  public init(image: ImageAsset, frame: DriverRect) {
    self.image = image
    self.frame = frame
  }

  /// Converts a normalized box to its full bounds in global screen points.
  public func bounds(for box: NormalizedBox) -> DriverRect {
    DriverRect(x: frame.x + box.left * frame.width, y: frame.y + box.top * frame.height,
      width: (box.right - box.left) * frame.width, height: (box.bottom - box.top) * frame.height)
  }

  public func point(for box: NormalizedBox) -> DriverPoint {
    bounds(for: box).center
  }

}

public struct AppObservation: Sendable, Equatable {
  public var app: AppRef
  public var windowId: Int?
  public var windowTitle: String?
  public var snapshot: DriverSnapshotResult?
  public var screenshot: Screenshot?
  /// The app is on the privacy block list: nothing of it may be sent anywhere.
  public var blocked: Bool

  public init(
    app: AppRef, windowId: Int? = nil, windowTitle: String? = nil,
    snapshot: DriverSnapshotResult? = nil, screenshot: Screenshot? = nil, blocked: Bool = false
  ) {
    self.app = app
    self.windowId = windowId
    self.windowTitle = windowTitle
    self.snapshot = snapshot
    self.screenshot = screenshot
    self.blocked = blocked
  }

  public var focusedElement: DriverElement? { snapshot?.elements.first { $0.focused == true } }
}

public protocol Perceiver: Sendable {
  func frontmostApp() async -> AppRef?
  func runningApp(bundleId: String) async -> AppRef?
  func runningAppNames() async -> [String]
  /// Snapshot (and optionally a screenshot) of the app's main window.
  func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation
}

extension Perceiver {
  public func runningApp(bundleId: String) async -> AppRef? { nil }
}

/// One element the decision model may pick.
public struct Candidate: Sendable, Equatable {
  /// The option label sent to the model, e.g. `e17`.
  public var id: String
  public var element: DriverElement
  /// `AXButton 'Neue Notiz' · Toolbar · x=812,y=44`
  public var label: String
  /// Pre-sort score against the target hints (higher first).
  public var score: Double

  public init(id: String, element: DriverElement, label: String, score: Double) {
    self.id = id
    self.element = element
    self.label = label
    self.score = score
  }
}

public struct CandidateSet: Sendable, Equatable {
  public var candidates: [Candidate]
  /// Interactive elements before the cut.
  public var interactiveCount: Int

  public init(candidates: [Candidate], interactiveCount: Int) {
    self.candidates = candidates
    self.interactiveCount = interactiveCount
  }

  public func candidate(_ id: String) -> Candidate? { candidates.first { $0.id == id } }
}

public protocol CandidateBuilding: Sendable {
  func build(from snapshot: DriverSnapshotResult, target: TargetSpec?, excludingPid: Int?, limit: Int) -> CandidateSet
  /// A compact outline of what is on screen, for state texts and System 2.
  func outline(of snapshot: DriverSnapshotResult, excludingPid: Int?, limit: Int) -> [String]
}

extension DriverRect {
  var center: DriverPoint { DriverPoint(x: x + width / 2, y: y + height / 2) }

  func contains(_ point: DriverPoint) -> Bool {
    x...x + width ~= point.x && y...y + height ~= point.y
  }
}

public enum ResolvedTarget: Codable, Sendable, Equatable {
  /// An element of the snapshot `snapshotId`.
  case element(snapshotId: String, element: DriverElement)
  /// A global screen point (box grounding).
  case point(DriverPoint)
  case box(DriverRect)
  case none

  public var centerPoint: DriverPoint? {
    switch self {
    case .element(_, let element):
      element.frame?.center
    case .box(let bounds): bounds.center
    case .point(let p): p
    case .none: nil
    }
  }
}

public struct ActionCommand: Codable, Sendable, Equatable {
  public var action: Action
  public var app: AppRef?
  public var windowId: Int?
  public var target: ResolvedTarget
  /// open_app / open_url: bring the app forward. False opens it behind the user's app.
  public var activate: Bool

  public init(action: Action, app: AppRef?, windowId: Int?, target: ResolvedTarget, activate: Bool = true) {
    self.action = action
    self.app = app
    self.windowId = windowId
    self.target = target
    self.activate = activate
  }
}

public struct ActionReport: Codable, Sendable, Equatable {
  public var route: String
  public var dispatched: Bool
  /// For open_app: the app that is now in front.
  public var app: AppRef?

  public init(route: String, dispatched: Bool, app: AppRef? = nil) {
    self.route = route
    self.dispatched = dispatched
    self.app = app
  }
}

public enum ActuationError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The driver (or system) refused. `code` is the driver's refusal code.
  case refused(code: String, message: String?, mayHaveDispatched: Bool)
  case driverUnavailable(String)
  case launchFailed(String)
  case unsupported(String)

  public var mayHaveDispatched: Bool {
    if case .refused(_, _, let may) = self { return may }
    return false
  }

  public var description: String {
    switch self {
    case .refused(let code, let message, let may):
      "refused \(code)\(message.map { ": \($0)" } ?? "")\(may ? " (may have dispatched)" : "")"
    case .driverUnavailable(let s): "driver unavailable: \(s)"
    case .launchFailed(let s): "launch failed: \(s)"
    case .unsupported(let s): "unsupported: \(s)"
    }
  }
}

public protocol Actuator: Sendable {
  func execute(_ command: ActionCommand) async throws -> ActionReport
}

// MARK: - Presentation

public enum Mind: String, Codable, Sendable { case system1 = "S1", system2 = "S2" }

public enum AgentPhase: String, Codable, Sendable {
  case planning, composing, lookingUp, acting, checking, confirming, repairing, done, failed, stopped, needsInput
}

public struct AgentStatus: Sendable, Equatable {
  public var phase: AgentPhase
  /// "Klicke", "Öffne App", "Prüfe Ergebnis…"
  public var activity: String
  /// "Neue Notiz"
  public var target: String?
  public var mind: Mind?

  public init(phase: AgentPhase, activity: String, target: String? = nil, mind: Mind? = nil) {
    self.phase = phase
    self.activity = activity
    self.target = target
    self.mind = mind
  }

  /// "Tätigkeit · Ziel"
  public var line: String { target.map { "\(activity) · \($0)" } ?? activity }
}

public protocol AgentPresenter: Sendable {
  func update(_ status: AgentStatus) async
  /// Ask the user to confirm a risky step. Returns false on cancel or stop.
  func confirm(_ prompt: String) async -> Bool
  /// Move the virtual cursor to a global point; `click` plays the click animation. `windowId` is
  /// the target window (CGWindowID): the cursor stacks just above it, so it stays visible on a
  /// background app's window without floating over the windows in front of it.
  func pointAt(_ point: DriverPoint, click: Bool, windowId: Int?) async
  /// The repairs are used up: ask whether to keep trying ("Weiter versuchen" / "Aufhören").
  func offerToContinue(_ message: String) async -> Bool
  /// Shows an answer to read (a `show` step): the pill grows into a card until it is closed.
  func showAnswer(_ text: String) async
  /// A shell command that changes something: run it? ("Ausführen" / "Abbrechen").
  func confirmCommand(_ prompt: String) async -> Bool
}

extension AgentPresenter {
  public func showAnswer(_ text: String) async {}
  public func offerToContinue(_ message: String) async -> Bool { await confirm(message) }
  public func confirmCommand(_ prompt: String) async -> Bool { await confirm(prompt) }
}

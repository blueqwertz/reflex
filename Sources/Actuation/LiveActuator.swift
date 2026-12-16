#if canImport(AppKit)
import AIComputerDriverKit
import AppKit
import DriverHost
import Foundation
import ReflexCore

/// `Actuator` on the real system: driver primitives through `DriverService` (AX first, see
/// `ActionMapper`), and NSWorkspace for `open_app` / `open_url`.
public actor LiveActuator: Actuator {
  private let driver: DriverService
  private let log = ReflexLog.logger("actuation")

  public init(driver: DriverService) {
    self.driver = driver
  }

  public func execute(_ command: ActionCommand) async throws -> ActionReport {
    switch command.action.kind {
    case .openApp: return try await openApp(command.action, activate: command.activate)
    case .openURL: return try await openURL(command.action, activate: command.activate)
    case .wait: return ActionReport(route: "none", dispatched: false)
    case .generate, .show, .terminal, .delegate: throw ActuationError.unsupported("\(command.action.kind.rawValue) runs in the orchestrator")
    default: return try await perform(command)
    }
  }

  // MARK: Driver actions

  private func perform(_ command: ActionCommand) async throws -> ActionReport {
    guard let app = command.app else { throw ActuationError.unsupported("no target app") }
    let window = command.windowId == nil ? WindowLocator.mainWindow(pid: app.pid) : nil
    let windowId = command.windowId ?? window?.windowId
    guard let windowId else { throw ActuationError.refused(code: "targetGone", message: "no window", mayHaveDispatched: false) }
    let target = DriverTarget(pid: app.pid, windowId: windowId)
    let primitives: [DriverPrimitive]
    do {
      let keyEvents = command.action.kind == .type ? await Self.needsKeyEvents(app) : false
      primitives = try ActionMapper.primitives(for: command.action, target: command.target, keyEvents: keyEvents)
    } catch {
      throw ActuationError.unsupported(String(describing: error))
    }
    do {
      return try await run(primitives, target: target, app: app)
    } catch let error as ActuationError {
      // The AX route was refused before anything was sent: try the event route once.
      guard case .refused(_, _, false) = error else { throw error }
      let windowFrame = WindowLocator.windows(pid: app.pid).first { $0.windowId == windowId }?.bounds ?? window?.bounds
      guard let fallback = ActionMapper.fallback(for: command.action, target: command.target, windowFrame: windowFrame)
      else { throw error }
      log.notice("AX route refused (\(error.description)); trying events")
      return try await run(fallback, target: target, app: app)
    }
  }

  private func run(_ primitives: [DriverPrimitive], target: DriverTarget, app: AppRef) async throws -> ActionReport {
    var route = "none"
    var dispatched = false
    for (i, primitive) in primitives.enumerated() {
      if Self.needsKeyScope(primitive) { try await Self.waitForUserPause() }
      do {
        let receipt = try await driver.perform(target, primitive)
        route = receipt.route.rawValue
        dispatched = dispatched || receipt.dispatched
      } catch {
        throw Self.map(error, earlierDispatched: dispatched || i > 0)
      }
    }
    return ActionReport(route: route, dispatched: dispatched, app: app)
  }

  /// Clicks, keys and text briefly make the target window key (window-routed, the app stays in
  /// the background). Keystrokes the user types in that moment could land there, so these wait
  /// until the user has paused typing for a moment (at most 3 s).
  static func needsKeyScope(_ primitive: DriverPrimitive) -> Bool {
    switch primitive {
    case .pointer, .keys, .text, .drag: true
    default: false
    }
  }

  static func waitForUserPause(quiet: Double = 0.6, limit: Duration = .seconds(3)) async throws {
    let start = ContinuousClock.now
    while ContinuousClock.now - start < limit {
      let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
      guard sinceKey < quiet else { return }
      try await Task.sleep(for: .milliseconds(100))
    }
  }

  /// Driver failures → `ActuationError`. A broken stream or timeout may have dispatched (§8.11).
  static func map(_ failure: DriverClientFailure, earlierDispatched: Bool) -> ActuationError {
    switch failure {
    case .refused(let f):
      // kAXErrorInvalidUIElement from an AX action: the element went away during the call,
      // usually because the action worked (a pressed link navigated). Treat as dispatched so
      // the result is checked instead of reported as a failure.
      let vanished = f.message?.contains("AXError -25202") == true
      return .refused(code: f.code.rawValue, message: f.message,
        mayHaveDispatched: f.mayHaveDispatched || earlierDispatched || vanished)
    case .exited: return .refused(code: "exited", message: "driver exited", mayHaveDispatched: true)
    case .timedOut: return .refused(code: "timedOut", message: "driver timed out", mayHaveDispatched: true)
    case .cancelled(let sent): return .refused(code: "cancelled", message: nil, mayHaveDispatched: sent || earlierDispatched)
    case .notRunning: return .driverUnavailable("not running")
    case .launch(let why): return .driverUnavailable(why)
    case .malformed(let why): return .driverUnavailable("malformed answer: \(why)")
    }
  }

  /// Chromium browsers, Electron apps and CEF apps (Spotify) accept AX text only on the surface
  /// (see ActionMapper): Spotify's search field showed the AX-inserted text but never searched.
  @MainActor
  static func needsKeyEvents(_ app: AppRef) -> Bool {
    if let id = app.bundleId, ActionMapper.keyEventBundlePrefixes.contains(where: { id.hasPrefix($0) }) {
      return true
    }
    guard let bundle = NSRunningApplication(processIdentifier: pid_t(app.pid))?.bundleURL else { return false }
    let frameworks = bundle.appendingPathComponent("Contents/Frameworks")
    return ["Electron Framework.framework", "Chromium Embedded Framework.framework"].contains {
      FileManager.default.fileExists(atPath: frameworks.appendingPathComponent($0).path)
    }
  }

  // MARK: System actions

  // AppKit objects (NSWorkspace, NSRunningApplication) stay on the main actor; only the
  // Sendable AppRef crosses back.
  private func openApp(_ action: Action, activate: Bool) async throws -> ActionReport {
    let app = try await Self.launch(bundleId: action.bundleId, name: action.appName, activate: activate)
    log.info("opened \(app.displayName)")
    return ActionReport(route: "workspace", dispatched: true, app: app)
  }

  private func openURL(_ action: Action, activate: Bool) async throws -> ActionReport {
    guard let raw = action.url, let url = URL(string: ActionMapper.normalizedURL(raw)), url.scheme != nil else {
      throw ActuationError.unsupported("invalid url")
    }
    let app = try await Self.open(url, activate: activate)
    return ActionReport(route: "workspace", dispatched: true, app: app)
  }

  @MainActor
  static func launch(bundleId: String?, name: String?, activate: Bool = true) async throws -> AppRef {
    var url: URL?
    if let bundleId { url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) }
    if url == nil, let name { url = applicationURL(named: name) }
    guard let url else { throw ActuationError.launchFailed("app not found: \(bundleId ?? name ?? "?")") }
    let configuration = NSWorkspace.OpenConfiguration()
    // In the background the app starts (or stays) behind the user's app; Reflex works in its
    // window through AX and window-routed events, which need no focus.
    configuration.activates = activate
    let running: NSRunningApplication
    do {
      running = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    } catch {
      throw ActuationError.launchFailed(error.localizedDescription)
    }
    // A hidden app has no window to work in: show it without activating it.
    if running.isHidden { running.unhide() }
    // Wait (≤ 5 s) until it has a window (and is frontmost when asked), so the next step can see it.
    // Launchers/updaters can exit and hand the window to a different process.
    // Rebind only to the same bundle at the same installation path.
    let identity = running.bundleIdentifier ?? Bundle(url: url)?.bundleIdentifier
    var owner = running
    for _ in 0..<50 {
      if !owner.isTerminated, owner.isActive || !activate, owner.isFinishedLaunching,
         WindowLocator.mainWindow(pid: Int(owner.processIdentifier)) != nil { break }
      if let identity, let replacement = NSRunningApplication.runningApplications(withBundleIdentifier: identity).first(where: {
        !$0.isTerminated && $0.processIdentifier != owner.processIdentifier &&
          $0.bundleURL?.standardizedFileURL == url.standardizedFileURL && ($0.isActive || !activate) &&
          $0.isFinishedLaunching && WindowLocator.mainWindow(pid: Int($0.processIdentifier)) != nil
      }) {
        owner = replacement
        break
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    return AppRef(pid: Int(owner.processIdentifier), bundleId: owner.bundleIdentifier, name: owner.localizedName)
  }

  @MainActor
  static func open(_ url: URL, activate: Bool = true) async throws -> AppRef {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = activate
    do {
      let app = try await NSWorkspace.shared.open(url, configuration: configuration)
      return AppRef(pid: Int(app.processIdentifier), bundleId: app.bundleIdentifier, name: app.localizedName)
    } catch {
      throw ActuationError.launchFailed(error.localizedDescription)
    }
  }

  /// Whether an app of this display name is installed (or running).
  @MainActor
  public static func isInstalled(named name: String) -> Bool { applicationURL(named: name) != nil }

  /// An app bundle by display name: running apps first, then the usual folders.
  @MainActor
  static func applicationURL(named name: String) -> URL? {
    let lower = name.lowercased()
    if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == lower }),
      let url = running.bundleURL
    {
      return url
    }
    let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities"]
      + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
    let fm = FileManager.default
    for folder in folders {
      guard let entries = try? fm.contentsOfDirectory(atPath: folder) else { continue }
      for entry in entries where entry.hasSuffix(".app") {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(entry)
        let bundleName = (entry as NSString).deletingPathExtension.lowercased()
        let display = fm.displayName(atPath: url.path).lowercased()
        if bundleName == lower || display == lower || (display as NSString).deletingPathExtension == lower {
          return url
        }
      }
    }
    return nil
  }
}
#endif

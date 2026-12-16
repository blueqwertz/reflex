#if canImport(AppKit) && canImport(ScreenCaptureKit)
import AIComputerDriverKit
import AppKit
import DriverHost
import Foundation
import ReflexCore

/// `Perceiver` on the real system: NSWorkspace for apps, the driver for the AX snapshot, and
/// ScreenCaptureKit for the window picture. Apps on the block list (§8.10) are reported as
/// `blocked` without reading anything from them.
public actor LivePerceiver: Perceiver {
  private let driver: DriverService
  private let capture: ScreenCaptureService
  private let blockedBundleIds: Set<String>
  private let maxElements: Int
  private let ownPid: Int
  private var prepared: Set<Int> = []
  private var recovery = SparseRecoveryPolicy()
  private let log = ReflexLog.logger("perception")

  public init(
    driver: DriverService, capture: ScreenCaptureService = ScreenCaptureService(), blockedBundleIds: [String],
    maxElements: Int = 1500, ownPid: Int = Int(ProcessInfo.processInfo.processIdentifier)
  ) {
    self.driver = driver
    self.capture = capture
    self.blockedBundleIds = Set(blockedBundleIds.map { $0.lowercased() })
    self.maxElements = maxElements
    self.ownPid = ownPid
  }

  public func frontmostApp() async -> AppRef? {
    await MainActor.run {
      WindowLocator.frontmostApp().map { AppRef(pid: $0.pid, bundleId: $0.bundleId, name: $0.name) }
    }
  }

  public func runningAppNames() async -> [String] {
    await MainActor.run {
      NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular }
        .compactMap(\.localizedName)
        .sorted()
    }
  }

  public func runningApp(bundleId: String) async -> AppRef? {
    await MainActor.run {
      NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first.map {
        AppRef(pid: Int($0.processIdentifier), bundleId: $0.bundleIdentifier, name: $0.localizedName)
      }
    }
  }

  public func observe(_ app: AppRef, includeScreenshot: Bool) async throws -> AppObservation {
    if let bundle = app.bundleId?.lowercased(), blockedBundleIds.contains(bundle) {
      return AppObservation(app: app, blocked: true)
    }
    guard app.pid != ownPid else { return AppObservation(app: app) }
    guard let window = WindowLocator.mainWindow(pid: app.pid) else {
      // No normal window (e.g. a menu bar app or an app still launching).
      return AppObservation(app: app)
    }
    let target = DriverTarget(pid: app.pid, windowId: window.windowId)
    if !prepared.contains(app.pid) {
      // Once per app: turns on Chromium/Electron accessibility trees where needed (§8.7).
      await enableAccessibility(target, app: app)
      prepared.insert(app.pid)
    }
    let snapshot: DriverSnapshotResult
    do {
      snapshot = try await driver.snapshot(target, maxElements: maxElements)
    } catch {
      throw ActuationError.driverUnavailable("snapshot: \(error)")
    }
    let sparseness = SnapshotSparseness.assess(snapshot)
    recovery.noteSnapshot(pid: app.pid, sparseness)
    if recovery.takeRecoveryDue(pid: app.pid, now: Date()) {
      // Re-arm in parallel with vision. No polling and no new snapshot generation.
      Task { [driver] in
        _ = try? await driver.prepare(target, webAccessibility: true, keepAlive: false, skipWebTreeWait: true)
      }
    }
    var screenshot: Screenshot?
    if includeScreenshot {
      do {
        screenshot = try await capture.capture(windowId: window.windowId)
      } catch {
        log.notice("screenshot of \(app.displayName) failed: \(String(describing: error))")
      }
    }
    return AppObservation(
      app: app, windowId: window.windowId, windowTitle: snapshot.windowTitle ?? window.title, snapshot: snapshot,
      screenshot: screenshot)
  }

  private func enableAccessibility(_ target: DriverTarget, app: AppRef) async {
    do {
      let result = try await driver.prepare(target, webAccessibility: true, keepAlive: false)
      log.debug("prepare \(app.displayName): web accessibility \(result.webAccessibility?.rawValue ?? "-")")
    } catch {
      log.notice("prepare \(app.displayName) failed: \(String(describing: error))")
    }
  }
}
#endif

#if canImport(AppKit)
import AppKit
import CoreGraphics
import Foundation

/// Finds running apps and their windows for a `DriverTarget` (pid + WindowServer window number).
/// The driver addresses windows by number only; the host has to pick one first.
public enum WindowLocator {
  public struct AppInfo: Sendable, Equatable {
    public let pid: Int
    public let bundleId: String?
    public let name: String?
  }

  public struct WindowInfo: Sendable, Equatable {
    public let windowId: Int
    public let pid: Int
    public let title: String?
    public let bounds: CGRect
    public let isOnScreen: Bool
  }

  /// A running app by pid (all digits), bundle id or localized name (case-insensitive).
  @MainActor
  public static func app(matching query: String) -> AppInfo? {
    let apps = NSWorkspace.shared.runningApplications
    let found: NSRunningApplication?
    if let pid = Int32(query) {
      found = apps.first { $0.processIdentifier == pid }
    } else {
      let lower = query.lowercased()
      found =
        apps.first { $0.bundleIdentifier?.lowercased() == lower }
        ?? apps.first { $0.localizedName?.lowercased() == lower }
    }
    return found.map(info)
  }

  @MainActor
  public static func frontmostApp() -> AppInfo? {
    NSWorkspace.shared.frontmostApplication.map(info)
  }

  @MainActor
  private static func info(_ app: NSRunningApplication) -> AppInfo {
    AppInfo(pid: Int(app.processIdentifier), bundleId: app.bundleIdentifier, name: app.localizedName)
  }

  /// The app's normal-layer windows, front to back. On-screen windows come first.
  public static func windows(pid: Int) -> [WindowInfo] {
    let raw =
      CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    let all: [WindowInfo] = raw.compactMap { entry in
      guard
        let number = entry[kCGWindowNumber as String] as? NSNumber,
        let owner = entry[kCGWindowOwnerPID as String] as? NSNumber, owner.intValue == pid,
        (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0 == 0,
        let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
        let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
        bounds.width > 1, bounds.height > 1
      else { return nil }
      return WindowInfo(
        windowId: number.intValue, pid: pid, title: entry[kCGWindowName as String] as? String,
        bounds: bounds,
        isOnScreen: (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false)
    }
    // On-screen first, then titled windows: apps keep untitled helper windows on layer 0 (Notes
    // has a 500x500 one at 0,400) that the driver cannot match to an AX window. Front-to-back
    // order is kept within each group.
    func rank(_ w: WindowInfo) -> Int {
      (w.isOnScreen ? 0 : 2) + ((w.title?.isEmpty ?? true) ? 1 : 0)
    }
    return all.enumerated()
      .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
      .map(\.element)
  }

  /// The window an action on `pid` should go to: its frontmost on-screen normal window.
  public static func mainWindow(pid: Int) -> WindowInfo? {
    windows(pid: pid).first
  }
}
#endif

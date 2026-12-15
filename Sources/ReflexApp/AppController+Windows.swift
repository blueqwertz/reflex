import AppKit
import ReflexCore
import SwiftUI

// Settings and history windows (6.1).
extension AppController {
  func showSettings() {
    let model = SettingsModel(settings: settings, secrets: secrets, memory: memory) { [weak self] new in
      guard let self else { return }
      try self.settingsStore.save(new)
      self.settings = new
      self.voice?.update(settings: new)
      self.log.notice("settings saved")
    }
    let view = SettingsView(model: model) { [weak self] in self?.onboarding.show() }
    windows.show("settings", title: "Reflex – Einstellungen", view: view)
  }

  func showHistory() {
    let directory = SettingsStore.supportDirectory.appendingPathComponent("Logs")
    func view() -> HistoryView {
      HistoryView(items: TaskHistory.load(directory: directory)) { [weak self] in
        self?.windows.replace("history", view: view())
      }
    }
    windows.show("history", title: "Reflex – Verlauf", view: view())
  }
}

/// Keeps one window per key; showing an open one brings it to the front with new content.
@MainActor
final class WindowRegistry {
  private var windows: [String: NSWindow] = [:]

  func show<V: View>(_ key: String, title: String, view: V) {
    if let window = windows[key], window.isVisible {
      window.contentView = NSHostingView(rootView: view)
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
      return
    }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.titled, .closable, .resizable],
      backing: .buffered, defer: false)
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    window.center()
    windows[key] = window
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  func replace<V: View>(_ key: String, view: V) {
    windows[key]?.contentView = NSHostingView(rootView: view)
  }
}

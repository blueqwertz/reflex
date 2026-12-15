import AppKit
import ReflexCore
import SwiftUI

/// Shows the onboarding window. Opened at launch while anything required is missing, and from
/// the menu bar ("Einrichtung…").
@MainActor
final class OnboardingWindowController {
  private var window: NSWindow?
  private let secrets: any SecretStore

  init(secrets: any SecretStore) {
    self.secrets = secrets
  }

  /// Required permissions granted, Jev key stored and at least one language-model provider connected.
  var isComplete: Bool {
    Permission.allRequiredGranted && SecretKey.required.allSatisfy { secrets.secret($0) != nil }
      && ProviderCatalog.all.contains { $0.isLLM && secrets.secret($0.secretKey) != nil }
  }

  func show() {
    if let window {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
      return
    }
    let model = OnboardingModel(secrets: secrets) { [weak self] in self?.close() }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
      styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.title = "Reflex – Einrichtung"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: OnboardingView(model: model))
    window.center()
    self.window = window
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  func close() {
    window?.close()
    window = nil
  }
}

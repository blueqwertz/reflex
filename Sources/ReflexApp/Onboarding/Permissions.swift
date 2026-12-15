import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics

/// The three privacy permissions Reflex needs (§8.1). Checks are cheap and side-effect free;
/// `request` shows the system prompt where macOS has one, and `openSettings` opens the matching
/// pane of System Settings.
enum Permission: String, CaseIterable, Identifiable, Sendable {
  case accessibility
  case screenRecording
  case microphone

  var id: String { rawValue }

  var title: String {
    switch self {
    case .accessibility: "Bedienungshilfen"
    case .screenRecording: "Bildschirmaufnahme"
    case .microphone: "Mikrofon"
    }
  }

  var explanation: String {
    switch self {
    case .accessibility:
      "Damit Reflex Bedienelemente anderer Apps lesen und auslösen kann."
    case .screenRecording:
      "Damit System 1 bei unklaren Fällen einen Screenshot des Zielfensters sehen kann."
    case .microphone:
      "Für die Spracheingabe (rechte ⌥ halten). Die Erkennung läuft lokal."
    }
  }

  /// Without it Reflex cannot act at all. The microphone is optional (typing works without).
  var isRequired: Bool { self != .microphone }

  @MainActor
  var isGranted: Bool {
    switch self {
    case .accessibility: AXIsProcessTrusted()
    case .screenRecording: CGPreflightScreenCaptureAccess()
    case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
  }

  @MainActor
  func request() async {
    switch self {
    case .accessibility:
      // The literal value of kAXTrustedCheckOptionPrompt; the global is not concurrency-safe.
      let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
      _ = AXIsProcessTrustedWithOptions(options)
    case .screenRecording:
      _ = CGRequestScreenCaptureAccess()
    case .microphone:
      if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
      } else {
        openSettings()
      }
    }
  }

  var settingsURL: URL {
    let anchor =
      switch self {
      case .accessibility: "Privacy_Accessibility"
      case .screenRecording: "Privacy_ScreenCapture"
      case .microphone: "Privacy_Microphone"
      }
    return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
  }

  @MainActor
  func openSettings() {
    NSWorkspace.shared.open(settingsURL)
  }

  @MainActor
  static var allRequiredGranted: Bool { allCases.allSatisfy { !$0.isRequired || $0.isGranted } }
}

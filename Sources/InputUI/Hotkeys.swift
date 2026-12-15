import AppKit
@preconcurrency import KeyboardShortcuts

extension KeyboardShortcuts.Name {
  /// Opens the command panel. Default ⌥Space (§7).
  public static let openCommandPanel = Self("openCommandPanel", default: .init(.space, modifiers: [.option]))
  /// Stops the running task at once. Default ⌃⌥⎋ (§7).
  public static let killSwitch = Self("killSwitch", default: .init(.escape, modifiers: [.control, .option]))
}

/// Registers the two global hot keys. The recorder UI for changing them lives in the settings
/// window (`KeyboardShortcuts.Recorder`); KeyboardShortcuts persists the choice in UserDefaults.
@MainActor
public final class HotkeyController {
  public init(onOpenPanel: @escaping @MainActor () -> Void, onKill: @escaping @MainActor () -> Void) {
    KeyboardShortcuts.onKeyDown(for: .openCommandPanel) { onOpenPanel() }
    KeyboardShortcuts.onKeyDown(for: .killSwitch) { onKill() }
  }

  public func disable() {
    KeyboardShortcuts.disable(.openCommandPanel)
    KeyboardShortcuts.disable(.killSwitch)
  }

  public func enable() {
    KeyboardShortcuts.enable(.openCommandPanel)
    KeyboardShortcuts.enable(.killSwitch)
  }
}

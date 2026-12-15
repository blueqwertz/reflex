import AppKit

/// Entry point used by the thin XcodeGen app target (`App/ReflexMain.swift`).
public enum ReflexApplication {
  @MainActor
  public static func run() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    // NSApplication holds its delegate weakly; keep ours alive for the process lifetime.
    AppDelegate.retained = delegate
    app.delegate = delegate
    // A menu bar app: no Dock icon, no main menu (LSUIElement is also set in Info.plist).
    app.setActivationPolicy(.accessory)
    app.run()
  }
}

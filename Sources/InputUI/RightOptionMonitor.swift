import AppKit

/// Push-to-talk on the right ⌥ key (§7, VOICE.md). KeyboardShortcuts cannot bind a lone
/// modifier, so this watches `.flagsChanged` globally (other apps) and locally (our own panel).
///
/// A hold only counts as push-to-talk when no other key or mouse button was pressed while ⌥ was
/// down, so ⌥-shortcuts typed with the right ⌥ do not start listening: `onPress` fires after
/// `holdDelay`, and is skipped if anything else happened in between.
@MainActor
public final class RightOptionMonitor {
  /// kVK_RightOption
  static let rightOptionKeyCode: UInt16 = 61
  /// NX_DEVICERALTKEYMASK: set while the right ⌥ is down, independent of the left one.
  static let rightOptionDeviceMask: UInt = 0x40

  private var monitors: [Any] = []
  private var isDown = false
  private var fired = false
  private var pressWork: DispatchWorkItem?
  private var inputCountAtPress = 0

  public var holdDelay: TimeInterval = 0.15
  private let onPress: @MainActor () -> Void
  private let onRelease: @MainActor () -> Void

  public init(onPress: @escaping @MainActor () -> Void, onRelease: @escaping @MainActor () -> Void) {
    self.onPress = onPress
    self.onRelease = onRelease
  }

  public func start() {
    guard monitors.isEmpty else { return }
    let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
      MainActor.assumeIsolated { self?.handle(event) }
    }
    let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
      MainActor.assumeIsolated { self?.handle(event) }
      return event
    }
    monitors = [global, local].compactMap { $0 }
  }

  public func stop() {
    for monitor in monitors { NSEvent.removeMonitor(monitor) }
    monitors = []
    reset()
  }

  private func handle(_ event: NSEvent) {
    guard event.keyCode == Self.rightOptionKeyCode else {
      // Another modifier while holding: not push-to-talk.
      if isDown && !fired { cancelPending() }
      return
    }
    let down = event.modifierFlags.rawValue & Self.rightOptionDeviceMask != 0
    if down, !isDown {
      isDown = true
      fired = false
      inputCountAtPress = Self.inputCount()
      let work = DispatchWorkItem { [weak self] in
        MainActor.assumeIsolated { self?.fireIfClean() }
      }
      pressWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: work)
    } else if !down, isDown {
      let wasFired = fired
      reset()
      if wasFired { onRelease() }
    }
  }

  private func fireIfClean() {
    guard isDown, !fired else { return }
    guard Self.inputCount() == inputCountAtPress else { return }
    fired = true
    onPress()
  }

  private func cancelPending() {
    pressWork?.cancel()
    pressWork = nil
  }

  private func reset() {
    cancelPending()
    isDown = false
    fired = false
  }

  /// Key and mouse presses the window server has seen (same idea as Atd's ModifierTapMonitor).
  private static func inputCount() -> Int {
    let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    return types.reduce(0) { count, type in
      count &+ Int(CGEventSource.counterForEventType(.combinedSessionState, eventType: type))
    }
  }
}

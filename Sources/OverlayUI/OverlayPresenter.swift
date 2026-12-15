import AIComputerDriverKit
import AppKit
import OCUCursor
import ReflexCore

/// The orchestrator's `AgentPresenter`: drives the status pill and the virtual cursor.
@MainActor
public final class OverlayPresenter: AgentPresenter {
  public let pillModel = StatusPillModel()
  private let panel: StatusPillPanel
  private var pendingConfirm: CheckedContinuation<Bool, Never>?
  private var hideWork: DispatchWorkItem?
  /// Set by `halt`: a stopped task may still send updates on its way out; they are dropped so
  /// "Gestoppt" stays and the cursor does not move again.
  private var halted = false

  /// Called by the Stop button. The owner cancels the task; `stopRequested()` ends a pending
  /// confirmation.
  public var onStop: @MainActor () -> Void = {}
  public var cursorEnabled = true {
    didSet {
      VisualCursorConfiguration.current.enabled = cursorEnabled
      if !cursorEnabled { VirtualCursor.reset() }
    }
  }

  public init(language: String = "de", showMindBadge: Bool = true) {
    panel = StatusPillPanel(model: pillModel)
    pillModel.german = language.lowercased().hasPrefix("de")
    pillModel.showMindBadge = showMindBadge
    pillModel.onStop = { [weak self] in
      self?.stopRequested()
      self?.onStop()
    }
    pillModel.onConfirm = { [weak self] ok in self?.answerConfirm(ok) }
    pillModel.onCloseAnswer = { [weak self] in self?.hide() }
  }

  // MARK: AgentPresenter

  public func update(_ status: AgentStatus) async {
    guard !halted else { return }
    show(status)
  }

  public func showAnswer(_ text: String) async {
    guard !halted, !text.isEmpty else { return }
    panel.expanded = true
    pillModel.answer = text
    present()
  }

  public func offerToContinue(_ message: String) async -> Bool {
    await ask(message, labels: pillModel.german ? ("Weiter versuchen", "Aufhören") : ("Keep trying", "Stop"))
  }

  public func confirm(_ prompt: String) async -> Bool {
    await ask(prompt, labels: nil)
  }

  public func confirmCommand(_ prompt: String) async -> Bool {
    await ask(prompt, labels: pillModel.german ? ("Ausführen", "Abbrechen") : ("Run", "Cancel"))
  }

  private func ask(_ prompt: String, labels: (yes: String, no: String)?) async -> Bool {
    answerConfirm(false)  // never two at once
    guard !halted else { return false }
    pillModel.confirmLabels = labels
    pillModel.confirmPrompt = prompt
    // A prompt with details (a shell command) shows them below the pill.
    if prompt.contains("\n") { panel.expanded = true }
    present()
    return await withCheckedContinuation { continuation in
      pendingConfirm = continuation
    }
  }

  public func pointAt(_ point: DriverPoint, click: Bool, windowId: Int?) async {
    guard cursorEnabled, !halted else { return }
    let p = CGPoint(x: point.x, y: point.y)
    let window = windowId.flatMap(Self.cursorWindow)
    if click {
      VirtualCursor.click(at: p, in: window)
    } else {
      VirtualCursor.move(to: p, in: window)
    }
  }

  /// The target window's layer and frame from the window server, so the cursor orders itself
  /// directly above that window (also when its app is in the background) and follows it if it
  /// moves. Nil when the window is gone: the cursor then floats above everything.
  private static func cursorWindow(_ windowId: Int) -> VirtualCursor.Window? {
    guard windowId > 0,
      let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowId)) as? [[String: Any]],
      let entry = info.first
    else { return nil }
    let layer = entry[kCGWindowLayer as String] as? Int ?? 0
    let bounds = (entry[kCGWindowBounds as String] as? NSDictionary)
      .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
    return VirtualCursor.Window(windowID: CGWindowID(windowId), layer: layer, bounds: bounds)
  }

  // MARK: Control

  public func show(_ status: AgentStatus) {
    pillModel.status = status
    present()
    let dot = StatusDot(status)
    if dot.fadesOut, pillModel.answer != nil {
      // An answer stays until it is closed (or after two minutes).
      scheduleHide(after: 120)
      VirtualCursor.reset()
    } else if dot.fadesOut {
      scheduleHide(after: 2)
      VirtualCursor.reset()
    } else if dot == .error {
      scheduleHide(after: 6)
    } else if status.phase == .needsInput {
      // The task is over; the question stays long enough to read, Stop dismisses it earlier.
      scheduleHide(after: 20)
    }
  }

  /// Stop pressed (button or kill switch): a pending confirmation counts as "cancel".
  public func stopRequested() {
    answerConfirm(false)
  }

  /// Stop takes effect on screen at once: shows the final status, hides the cursor and ignores
  /// whatever the cancelled task still reports. `resume()` before the next task.
  public func halt(_ status: AgentStatus) {
    answerConfirm(false)
    halted = true
    VirtualCursor.reset()
    show(status)
  }

  public func resume() {
    halted = false
    clearAnswer()
  }

  public func hide() {
    hideWork?.cancel()
    panel.orderOut(nil)
    clearAnswer()
  }

  private func clearAnswer() {
    pillModel.answer = nil
    panel.expanded = false
  }

  private func answerConfirm(_ ok: Bool) {
    guard let continuation = pendingConfirm else { return }
    pendingConfirm = nil
    pillModel.confirmPrompt = nil
    pillModel.confirmLabels = nil
    panel.expanded = pillModel.answer != nil
    continuation.resume(returning: ok)
  }

  private func present() {
    hideWork?.cancel()
    panel.reposition()
    panel.orderFrontRegardless()
  }

  private func scheduleHide(after seconds: TimeInterval) {
    hideWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.hide() }
    }
    hideWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }
}

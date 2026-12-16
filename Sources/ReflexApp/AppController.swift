import AIComputerDriverKit
import AppKit
import InputUI
import OCUCursor
import OverlayUI
import ReflexCore

/// Owns the app's long-lived parts and wires them together: menu bar item, onboarding,
/// hot keys, command panel, push-to-talk, status pill, and (from `AppController+Task.swift`)
/// the task pipeline.
@MainActor
final class AppController {
  let log = ReflexLog.logger("app")
  let settingsStore = SettingsStore()
  var settings: ReflexSettings
  let secrets: any SecretStore = KeychainSecretStore()

  let panelModel = CommandPanelModel()
  lazy var panel = CommandPanel(model: panelModel)
  lazy var presenter = OverlayPresenter(language: settings.language, showMindBadge: settings.showMindBadge)
  lazy var onboarding = OnboardingWindowController(secrets: secrets)
  private var statusItem: NSStatusItem?
  private var hotkeys: HotkeyController?
  private var rightOption: RightOptionMonitor?

  /// The running task, if any. Cancelling it stops the orchestrator at its next checkpoint.
  var currentTask: Task<Void, Never>?
  /// Bumped by Stop: the cancelled task's late result is then ignored.
  var taskGeneration = 0
  /// Hooks set by the voice pipeline (`AppController+Voice.swift`).
  var voice: VoiceInput?
  /// Driver, perception and actuation, created on the first task (`AppController+Task.swift`).
  var pipeline: Pipeline?
  /// Built when the panel opens, so the plan call finds warm connections and a captured context.
  var prepared: (orchestrator: Orchestrator, at: Date)?
  /// Plans that ran through, reused for the same request in the same app (Phase 7).
  let planCache = PlanCache(url: PlanCache.defaultURL)
  /// What the agent learned in earlier tasks (repairs, "merk dir …").
  let memory = AgentMemory(url: AgentMemory.defaultURL)
  let windows = WindowRegistry()
  /// Routing and streaming of a direct answer in the panel (`AppController+Answer.swift`).
  var answerTask: Task<Void, Never>?
  /// Recent requests and their results (tasks and answers), for requests that build on them.
  var session: [EarlierRequest] = []

  init() {
    settings = settingsStore.load()
  }

  func start() {
    // The cursor shows where Reflex acts; it should not hold up the action (a full-length
    // glide took 1.4 s per click). 0.3 keeps the motion and lands in about 0.4 s.
    VisualCursorConfiguration.current = VisualCursorConfiguration(enabled: true, maxTempo: 0.3)
    installStatusItem()
    panelModel.onSubmit = { [weak self] request in self?.submit(request) }
    panelModel.onCancel = { [weak self] in self?.escapePressed() }
    panelModel.onFocusLost = { [weak self] in self?.panel.dismiss() }
    presenter.onStop = { [weak self] in self?.stopTask(reason: "stop button") }
    hotkeys = HotkeyController(
      onOpenPanel: { [weak self] in self?.togglePanel() },
      onKill: { [weak self] in self?.stopTask(reason: "kill switch") })
    let monitor = RightOptionMonitor(
      onPress: { [weak self] in self?.pushToTalkPressed() },
      onRelease: { [weak self] in self?.pushToTalkReleased() })
    monitor.start()
    rightOption = monitor
    setUpVoice()
    if !onboarding.isComplete { onboarding.show() }
  }

  func shutdown() {
    stopTask(reason: "quit")
    rightOption?.stop()
    shutdownPipeline()
  }

  // MARK: Panel

  func togglePanel() {
    if panel.isVisible {
      panel.dismiss()
    } else {
      panel.present()
      prepareTask()
    }
  }

  private func escapePressed() {
    if currentTask != nil {
      stopTask(reason: "escape")
    } else {
      endConversation()
      panelModel.clear()
      panel.dismiss()
    }
  }

  /// Stop button, kill switch, Escape: ends the task at once. The UI shows "Gestoppt" right away,
  /// model requests are cancelled, and the driver is shut down so an action in progress (typing a
  /// long text) ends with it; the next task starts a fresh driver. The cancelled task is not
  /// awaited, and a new task may start immediately.
  func stopTask(reason: String) {
    presenter.stopRequested()
    guard let task = currentTask else {
      // Nothing runs (e.g. the pill still shows a question or an error): Stop dismisses it.
      presenter.hide()
      return
    }
    log.notice("stopping task: \(reason)")
    task.cancel()
    currentTask = nil
    taskGeneration += 1
    presenter.halt(AgentStatus(phase: .stopped, activity: StatusText(language: settings.language).stopped))
    shutdownPipeline()
  }

  // MARK: Push-to-talk

  private func pushToTalkPressed() {
    guard currentTask == nil else { return }
    if !panel.isVisible {
      panel.present()
      prepareTask()
    }
    voice?.begin()
  }

  private func pushToTalkReleased() {
    voice?.end()
  }

  // MARK: Menu bar

  private func installStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: "Reflex")
    let menu = NSMenu()
    menu.addItem(withTitle: "Aufgabe eingeben…", action: #selector(MenuTarget.openPanel), keyEquivalent: "")
    menu.addItem(withTitle: "Stop", action: #selector(MenuTarget.stop), keyEquivalent: "")
    menu.addItem(.separator())
    menu.addItem(withTitle: "Einstellungen…", action: #selector(MenuTarget.openSettings), keyEquivalent: ",")
    menu.addItem(withTitle: "Verlauf…", action: #selector(MenuTarget.openHistory), keyEquivalent: "")
    menu.addItem(withTitle: "Einrichtung…", action: #selector(MenuTarget.openOnboarding), keyEquivalent: "")
    let debug = NSMenu()
    debug.addItem(withTitle: "Cursor-Demo", action: #selector(MenuTarget.cursorDemo), keyEquivalent: "")
    debug.addItem(withTitle: "Pillen-Demo", action: #selector(MenuTarget.pillDemo), keyEquivalent: "")
    debug.addItem(withTitle: "Notizen-Demo (fester Plan)", action: #selector(MenuTarget.notesDemo), keyEquivalent: "")
    let debugItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
    debugItem.submenu = debug
    menu.addItem(.separator())
    menu.addItem(debugItem)
    menu.addItem(.separator())
    menu.addItem(withTitle: "Reflex beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let target = MenuTarget(controller: self)
    for entry in menu.items + debug.items where entry.action != #selector(NSApplication.terminate(_:)) {
      entry.target = target
    }
    menuTarget = target
    item.menu = menu
    statusItem = item
  }

  private var menuTarget: MenuTarget?

  // MARK: Debug demos (§9 M1)

  func cursorDemo() {
    // Fly to the screen center, click, then to a corner and rest. Points are global top-left.
    guard let screen = NSScreen.main else { return }
    let f = screen.frame
    let center = CGPoint(x: f.midX, y: f.height / 2)
    VirtualCursor.move(to: center)
    VirtualCursor.click(at: CGPoint(x: center.x + 220, y: center.y - 140))
    VirtualCursor.settle(at: CGPoint(x: center.x - 260, y: center.y + 120))
  }

  func pillDemo() {
    let steps: [(AgentStatus, Double)] = [
      (AgentStatus(phase: .planning, activity: StatusText(language: settings.language).planning, mind: .system2), 0),
      (AgentStatus(phase: .acting, activity: "Öffne App", target: "Notizen", mind: .system1), 1.5),
      (AgentStatus(phase: .acting, activity: "Klicke", target: "Neue Notiz", mind: .system1), 3),
      (AgentStatus(phase: .checking, activity: "Prüfe Ergebnis…", mind: .system1), 4.5),
      (AgentStatus(phase: .done, activity: "Fertig"), 6),
    ]
    guard currentTask == nil else { return }
    let presenter = self.presenter
    // Runs as the current task so Stop and the kill switch cancel it like a real one (§9 M1).
    presenter.resume()
    let generation = taskGeneration
    currentTask = Task { @MainActor [weak self] in
      defer { if self?.taskGeneration == generation { self?.currentTask = nil } }
      do {
        var elapsed = 0.0
        for (status, at) in steps {
          try await Task.sleep(for: .seconds(at - elapsed))
          elapsed = at
          presenter.show(status)
        }
        try await Task.sleep(for: .seconds(2.5))
        let ok = await presenter.confirm("Senden an Anna?")
        try Task.checkCancellation()
        presenter.show(AgentStatus(phase: ok ? .done : .stopped, activity: ok ? "Bestätigt" : "Abgebrochen"))
      } catch {
        presenter.show(AgentStatus(phase: .stopped, activity: "Gestoppt"))
      }
    }
  }
}

/// Objective-C target for the menu items (AppController itself stays a plain Swift class).
@MainActor
final class MenuTarget: NSObject {
  unowned let controller: AppController
  init(controller: AppController) { self.controller = controller }

  @objc func openPanel() {
    controller.panel.present()
    controller.prepareTask()
  }
  @objc func stop() { controller.stopTask(reason: "menu") }
  @objc func openSettings() { controller.showSettings() }
  @objc func openHistory() { controller.showHistory() }
  @objc func openOnboarding() { controller.onboarding.show() }
  @objc func cursorDemo() { controller.cursorDemo() }
  @objc func pillDemo() { controller.pillDemo() }
  @objc func notesDemo() { controller.runNotesDemo() }
}

import AppKit
import Actuation
import DriverHost
import Foundation
import OverlayUI
import Perception
import ReflexCore

/// The long-lived, model-independent half of the task pipeline. Models are built per task, so
/// changed settings or keys apply to the next task without a restart.
struct Pipeline {
  let driver: DriverService
  let perceiver: LivePerceiver
  let actuator: LiveActuator
  let log: DecisionLog
}

extension AppController {
  /// Plans with System 2 and executes (§6.3).
  /// `earlier`: lines of earlier requests this one builds on (`ContextCarry`).
  func startTask(_ request: String, earlier: [String] = []) {
    launch(request) { orchestrator in await orchestrator.run(request: request, earlier: earlier) }
  }

  /// Phase 4 acceptance (4.5): the Notes task with a fixed plan, System 1 only.
  func runNotesDemo() {
    launch("Notizen-Demo") { orchestrator in
      await orchestrator.run(plan: Self.notesPlan, request: "Neue Notiz mit dem Text „Reflex-Test“")
    }
  }

  /// Panel opened: build the orchestrator now and let it warm up (Phase 7).
  func prepareTask() {
    guard currentTask == nil else { return }
    do {
      let orchestrator = try makeOrchestrator()
      prepared = (orchestrator, Date())
      Task { await orchestrator.prefetch() }
    } catch {
      log.notice("prepare failed: \(String(describing: error))")
    }
  }

  func shutdownPipeline() {
    guard let driver = pipeline?.driver else { return }
    pipeline = nil
    Task { await driver.stop() }
  }

  // MARK: Private

  private func launch(_ label: String, _ body: @escaping @Sendable (Orchestrator) async -> TaskResult) {
    guard currentTask == nil else { return }
    let orchestrator: Orchestrator
    do {
      if let p = prepared, Date().timeIntervalSince(p.at) < 60 {
        orchestrator = p.orchestrator
      } else {
        orchestrator = try makeOrchestrator()
      }
      prepared = nil
    } catch {
      log.error("task setup failed: \(String(describing: error))")
      presenter.show(AgentStatus(phase: .failed, activity: "Einrichtung unvollständig", target: "\(error)"))
      return
    }
    presenter.resume()
    presenter.show(AgentStatus(phase: .planning, activity: StatusText(language: settings.language).planning, target: label, mind: .system2))
    let generation = taskGeneration
    currentTask = Task { [weak self] in
      let result = await body(orchestrator)
      self?.taskFinished(result, request: label, generation: generation)
    }
  }

  private func taskFinished(_ result: TaskResult, request: String, generation: Int) {
    remember(request: request, result: result)
    // A stopped task finishes later; Stop already cleaned up and a new task may be running.
    guard generation == taskGeneration else {
      log.notice("stopped task ended: \(result.outcome.label)")
      return
    }
    currentTask = nil
    let s = result.stats
    log.notice(
      "task \(result.outcome.label): \(String(format: "%.1f", s.durationSeconds)) s, \(s.decisionCalls) decision / \(s.reasoningCalls) reasoning calls, escalations \(s.escalations)")
  }

  private func makeOrchestrator() throws -> Orchestrator {
    let settings = self.settings
    let pipeline = try self.pipeline ?? makePipeline(settings)
    self.pipeline = pipeline
    let decision = try ModelFactory.decision(settings.decision, secrets: secrets)
    // Without an Anthropic key, handwritten plans still run (System 1 only).
    var reasoning: (any ReasoningModel)?
    do {
      reasoning = try ModelFactory.reasoning(settings.reasoning, secrets: secrets)
    } catch {
      log.notice("System 2 unavailable, Jev handles supported local actions: \(String(describing: error))")
    }
    let difficult: (any ReasoningModel)? = settings.reasoningDifficult.flatMap {
      try? ModelFactory.reasoning($0, secrets: secrets)
    }
    return Orchestrator(
      dependencies: Orchestrator.Dependencies(
        perceiver: pipeline.perceiver, candidates: CandidateBuilder(), actuator: pipeline.actuator,
        decision: decision, reasoning: reasoning, difficultReasoning: difficult, presenter: presenter,
        log: pipeline.log, ownPid: Int(ProcessInfo.processInfo.processIdentifier),
        planCache: planCache, memory: settings.memory ? memory : nil, shell: LocalShell(),
        terminalDirectory: { await Self.finderFolder() },
        appInstalled: { name in await LiveActuator.isInstalled(named: name) },
        build: Self.buildInfo),
      settings: settings)
  }

  /// "0.1 (3) 1d09759": version, build number and git commit from Info.plist.
  static var buildInfo: String {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "?"
    let number = info["CFBundleVersion"] as? String ?? "?"
    let commit = info["ReflexGitCommit"] as? String ?? "unknown"
    return "\(version) (\(number)) \(commit)"
  }

  private func makePipeline(_ settings: ReflexSettings) throws -> Pipeline {
    guard let executable = DriverLaunch.bundled() else { throw PipelineError.driverMissing }
    let logs = SettingsStore.supportDirectory.appendingPathComponent("Logs")
    try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
    let driver = DriverService(executable: executable, logFile: logs.appendingPathComponent("driver.log"))
    return Pipeline(
      driver: driver,
      perceiver: LivePerceiver(driver: driver, blockedBundleIds: settings.blockedApps),
      actuator: LiveActuator(driver: driver),
      log: DecisionLog(directory: logs, saveImages: settings.logImages))
  }

  /// The folder open in the frontmost Finder window, for terminal steps on "diesen Ordner".
  /// Asked through osascript in a child process, so the first-time permission prompt never
  /// blocks the main thread. Nil when Finder is not in front or has no window.
  nonisolated static func finderFolder() async -> String? {
    let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    guard front == "com.apple.finder" else { return nil }
    let script =
      "osascript -e 'tell application \"Finder\" to if (count of Finder windows) > 0 then return POSIX path of (target of front Finder window as alias)'"
    guard
      let result = try? await LocalShell().run(
        script, directory: FileManager.default.homeDirectoryForCurrentUser.path, timeout: .seconds(15)),
      result.exitCode == 0
    else { return nil }
    let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    return path.hasPrefix("/") ? path : nil
  }

  enum PipelineError: Error, CustomStringConvertible {
    case driverMissing
    var description: String { "reflex-driver fehlt im App-Bundle" }
  }

  static let notesPlan = Plan(
    goal: "Neue Notiz mit dem Text „Reflex-Test“",
    steps: [
      Step(
        id: "open", intent: "Notizen öffnen", action: .openApp(bundleId: "com.apple.Notes"),
        postcondition: "Das Fenster der App Notizen ist vorne."),
      Step(
        id: "new", intent: "Neue Notiz anlegen", action: .key("cmd+n"),
        precondition: "Die App Notizen ist vorne.", postcondition: "Eine neue, leere Notiz ist geöffnet.",
        risk: .reversible),
      Step(
        id: "type", intent: "Text eingeben", action: .type("Reflex-Test"),
        target: TargetSpec(description: "Der Textbereich der neuen Notiz", roleHint: "AXTextArea"),
        postcondition: "Die Notiz enthält den Text „Reflex-Test“.", risk: .reversible),
    ])
}

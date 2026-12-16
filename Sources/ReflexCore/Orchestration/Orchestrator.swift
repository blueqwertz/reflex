import AIComputerDriverKit
import Foundation

/// How a task ended.
public enum TaskOutcome: Sendable, Equatable {
  case succeeded
  case failed(String)
  /// The user stopped it (Stop button, kill switch, or cancelled task).
  case stopped
  /// The user declined a risky step.
  case declined(stepId: String)
  /// System 2 needs more information; the task ends and the question is shown.
  case needsInput(String)

  public var label: String {
    switch self {
    case .succeeded: "succeeded"
    case .failed(let why): "failed: \(why)"
    case .stopped: "stopped"
    case .declined(let id): "declined \(id)"
    case .needsInput(let q): "needs input: \(q)"
    }
  }
}

public struct TaskResult: Sendable, Equatable {
  public var outcome: TaskOutcome
  public var stats: TaskStats
  public var plan: Plan?
  /// The last text shown to the user (a show step, a terminal summary), for later requests.
  public var answer: String? = nil
}

/// The executor of HANDOFF §6.3. It knows only the three model protocols (§11 rule 1) and the
/// ports in `Ports.swift`; everything concrete is injected.
///
/// Cancellation: cancel the `Task` that awaits `run`. Every await point checks for it; a running
/// driver action finishes, nothing new starts.
public actor Orchestrator {
  public struct Dependencies: Sendable {
    public var perceiver: any Perceiver
    public var candidates: any CandidateBuilding
    public var actuator: any Actuator
    public var decision: any DecisionModel
    /// Fast model for the first plan (Phase 7). Nil plans with `reasoning`.
    public var planner: (any ReasoningModel)?
    /// Nil runs handwritten plans only; escalations then end the task (Phase 4 without System 2).
    /// Also plans risky requests and takes over when the planner fails.
    public var reasoning: (any ReasoningModel)?
    /// Used for repairs after the first one failed (HANDOFF §11: Opus for hard repairs).
    public var difficultReasoning: (any ReasoningModel)?
    public var presenter: any AgentPresenter
    public var log: DecisionLog?
    /// Plans that ran through, reused for the same request in the same app (Phase 7).
    public var planCache: PlanCache?
    /// Our own process id: its windows and elements are never candidates (§8.3).
    public var ownPid: Int?
    /// Notes from earlier tasks: read into planning and repair prompts, written when a repair
    /// taught something or the user asked to remember a fact. Nil: no memory.
    public var memory: AgentMemory?
    /// Runs the commands of `terminal` steps. Nil: such steps fail.
    public var shell: (any ShellRunning)?
    /// The folder terminal commands start in (the one open in Finder); nil: the home folder.
    public var terminalDirectory: (@Sendable () async -> String?)?

    public init(
      perceiver: any Perceiver, candidates: any CandidateBuilding, actuator: any Actuator,
      decision: any DecisionModel, reasoning: (any ReasoningModel)? = nil,
      difficultReasoning: (any ReasoningModel)? = nil, presenter: any AgentPresenter,
      log: DecisionLog? = nil, ownPid: Int? = nil, planner: (any ReasoningModel)? = nil,
      planCache: PlanCache? = nil, memory: AgentMemory? = nil, shell: (any ShellRunning)? = nil,
      terminalDirectory: (@Sendable () async -> String?)? = nil
    ) {
      self.memory = memory
      self.shell = shell
      self.terminalDirectory = terminalDirectory
      self.planner = planner
      self.planCache = planCache
      self.perceiver = perceiver
      self.candidates = candidates
      self.actuator = actuator
      self.decision = decision
      self.reasoning = reasoning
      self.difficultReasoning = difficultReasoning
      self.presenter = presenter
      self.log = log
      self.ownPid = ownPid
    }
  }

  private let deps: Dependencies
  private let settings: ReflexSettings
  private let policy: EscalationPolicy
  private let text: StatusText
  private let logger = ReflexLog.logger("orchestrator")
  /// Injected for tests: how the orchestrator waits.
  private let sleep: @Sendable (Duration) async throws -> Void

  // Per-task state.
  private var taskId = ""
  private var stats = TaskStats()
  private var currentApp: AppRef?
  private var lastDecisionSummary: [String] = []
  /// Facts the user asked to remember (saved unless the task was stopped) and lessons from
  /// repairs (saved only when the task succeeds).
  private var noteRequests: [String] = []
  private var lessons: [String] = []
  /// Texts written by `generate` steps, by name; later steps use them as `{{name}}`.
  private var generated: [String: String] = [:]
  /// Earlier requests of the conversation this one builds on (see `ContextCarry`).
  private var earlier: [String] = []
  /// The last text shown in the pill during this task.
  private var shownAnswer: String?
  /// The step that runs is the plan's last (open_app then comes forward, see workInBackground).
  private var isLastStep = false
  /// Commands a terminal step may run before it gives up.
  static let terminalTurns = 12
  /// Context captured when the panel opened (Phase 7), used if still fresh and the same app is
  /// in front.
  private var prefetched: (context: ReasoningContext, at: ContinuousClock.Instant, pid: Int?)?
  static let prefetchMaxAge: Duration = .seconds(10)
  private var prefetchTask: Task<Void, Never>?

  public init(
    dependencies: Dependencies, settings: ReflexSettings,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.deps = dependencies
    self.settings = settings
    self.policy = EscalationPolicy(
      thresholds: settings.thresholds(forDecisionModel: dependencies.decision.descriptor.modelId))
    self.text = StatusText(language: settings.language)
    self.sleep = sleep
  }

  // MARK: - Entry points

  /// Plans (cached plan, fast planner, or System 2), then executes.
  public func run(request: String, earlier: [String] = []) async -> TaskResult {
    begin(request)
    self.earlier = earlier
    let started = ContinuousClock.now
    do {
      await deps.presenter.update(AgentStatus(phase: .planning, activity: text.planning, mind: .system2))
      let front = await deps.perceiver.frontmostApp()
      if let outcome = try await runCalendarRead(request, front: front) {
        return await finish(outcome, started: started, plan: nil)
      }
      let key = PlanCache.Key(request: request, bundleId: front?.bundleId)
      if settings.planCache, let cache = deps.planCache, let cached = await cache.plan(for: key) {
        logger.notice("plan from cache (\(cached.steps.count) steps)")
        await logEntry(.reasoning, reason: "plan-cache", detail: cached.goal)
        let result = await execute(plan: cached, request: request, started: started)
        if case .failed = result.outcome { await cache.remove(key) }
        return result
      }
      guard deps.reasoning != nil || deps.planner != nil else {
        return await finish(.failed("no reasoning model configured"), started: started, plan: nil)
      }
      let context = try await planningContext(front: front)
      let plan = try await makePlan(request: request, context: context)
      try plan.validate()
      noteRequests = (plan.remember ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      let result = await execute(plan: plan, request: request, started: started)
      if settings.planCache, result.outcome == .succeeded, result.stats.escalations.isEmpty {
        await deps.planCache?.store(plan, for: key)
      }
      return result
    } catch is CancellationError {
      return await finish(.stopped, started: started, plan: nil)
    } catch {
      if Task.isCancelled { return await finish(.stopped, started: started, plan: nil) }
      return await finish(.failed("planning: \(error)"), started: started, plan: nil)
    }
  }

  /// Called when the panel opens: warms the model connections and captures the planning context
  /// while the user is still speaking or typing. `run` waits for a capture still in progress.
  public func prefetch() {
    let planner = deps.planner
    let reasoning = deps.reasoning
    Task.detached {
      async let a: Void = planner?.warmUp() ?? ()
      async let b: Void = reasoning?.warmUp() ?? ()
      _ = await (a, b)
    }
    prefetchTask = Task { await self.capturePrefetch() }
  }

  private func capturePrefetch() async {
    let front = await deps.perceiver.frontmostApp()
    if let context = try? await reasoningContext(includeScreenshot: settings.planScreenshot) {
      prefetched = (context, ContinuousClock.now, front?.pid)
    }
  }

  private func planningContext(front: AppRef?) async throws -> ReasoningContext {
    if let task = prefetchTask { await task.value }
    prefetchTask = nil
    defer { prefetched = nil }
    if let p = prefetched, ContinuousClock.now - p.at < Self.prefetchMaxAge, p.pid == front?.pid {
      var context = p.context
      context.now = Date()
      // The prefetch ran before the request was known; pick the notes for it now.
      context.memories = await memoryNotes(app: context.frontmostApp)
      context.earlier = earlier
      logger.info("planning context from prefetch")
      return context
    }
    return try await reasoningContext(includeScreenshot: settings.planScreenshot)
  }

  /// The fast planner first; System 2 for risky requests, risky plans and when the planner fails.
  private func makePlan(request: String, context: ReasoningContext) async throws -> Plan {
    if let planner = deps.planner, !(RiskyRequest.matches(request) && deps.reasoning != nil) {
      do {
        let plan = try await timedReasoning(phase: "plan", model: planner) {
          try await planner.plan(request: request, context: context)
        }
        try plan.validate()
        guard plan.steps.contains(where: { $0.risk == .irreversible }), deps.reasoning != nil else { return plan }
        try Task.checkCancellation()
        logger.notice("fast plan has an irreversible step; System 2 plans it")
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // A cancelled call can surface as another error; stopping must not fall back to System 2.
        try Task.checkCancellation()
        guard deps.reasoning != nil else { throw error }
        logger.notice("planner failed, System 2 plans: \(String(describing: error))")
        await logEntry(.reasoning, reason: "planner-fallback", detail: String(describing: error))
      }
    }
    guard let reasoning = deps.reasoning else { throw OrchestratorError.noReasoning }
    return try await timedReasoning(phase: "plan", model: reasoning) {
      try await reasoning.plan(request: request, context: context)
    }
  }

  enum OrchestratorError: Error { case noReasoning }

  /// Executes a given (e.g. handwritten) plan. System 2 is only used for escalations, if present.
  public func run(plan: Plan, request: String) async -> TaskResult {
    begin(request)
    let started = ContinuousClock.now
    do {
      try plan.validate()
    } catch {
      return await finish(.failed("invalid plan: \(error)"), started: started, plan: plan)
    }
    return await execute(plan: plan, request: request, started: started)
  }

  // MARK: - Plan loop

  private func begin(_ request: String) {
    taskId = UUID().uuidString.prefix(8).lowercased()
    stats = TaskStats(request: request)
    currentApp = nil
    lastDecisionSummary = []
    noteRequests = []
    lessons = []
    earlier = []
    shownAnswer = nil
    generated = [:]
  }

  private func execute(plan initial: Plan, request: String, started: ContinuousClock.Instant) async -> TaskResult {
    var plan = initial
    var index = 0
    var repairs = 0
    /// Repairs allowed before the user is asked whether to keep trying; each "yes" adds a round.
    var repairBudget = settings.maxRepairsPerTask
    var executed = 0
    var completed: [String] = []
    do {
      if currentApp == nil { currentApp = await deps.perceiver.frontmostApp() }
      while index < plan.steps.count {
        try Task.checkCancellation()
        executed += 1
        guard executed <= settings.maxStepsPerTask else {
          return await finish(.failed("too many steps"), started: started, plan: plan)
        }
        let step: Step
        do {
          step = try fillingGenerated(plan.steps[index])
        } catch {
          return await finish(.failed(String(describing: error)), started: started, plan: plan)
        }
        isLastStep = index == plan.steps.count - 1
        switch try await runStep(step) {
        case .done:
          completed.append(step.id)
          stats.stepsDone += 1
          index += 1
        case .declined:
          return await finish(.declined(stepId: step.id), started: started, plan: plan)
        case .failed(let why):
          return await finish(.failed(why), started: started, plan: plan)
        case .escalate(let reason):
          // Stop during a step often shows up as a failed decision; do not repair then.
          try Task.checkCancellation()
          stats.escalations.append(reason.rawValue)
          await logEntry(.escalation, stepId: step.id, reason: reason.rawValue, detail: lastDecisionSummary.joined(separator: " | "))
          logger.notice("escalation \(reason.rawValue) at step \(step.id)")
          guard let reasoning = repairs == 0 ? deps.reasoning : (deps.difficultReasoning ?? deps.reasoning) else {
            return await finish(.failed(text.failure(reason)), started: started, plan: plan)
          }
          if repairs >= repairBudget {
            // Out of repairs: the user decides instead of an error ("Weiter versuchen?").
            let reasonText = text.failure(reason)
            await deps.presenter.update(AgentStatus(phase: .confirming, activity: text.stuck, target: reasonText))
            guard await deps.presenter.offerToContinue(text.continuePrompt(reasonText)) else {
              return await finish(.failed("\(reasonText) (\(repairs) repairs)"), started: started, plan: plan)
            }
            try Task.checkCancellation()
            logger.notice("user: keep trying after \(repairs) repairs")
            await logEntry(.reasoning, reason: "continue", detail: "after \(repairs) repairs")
            repairBudget += settings.maxRepairsPerTask
          }
          repairs += 1
          await deps.presenter.update(AgentStatus(phase: .repairing, activity: text.rethinking, target: step.intent, mind: .system2))
          let repairRequest = RepairRequest(
            userRequest: request, plan: plan, currentStepId: step.id, reason: reason,
            completedStepIds: completed, context: try await reasoningContext(includeScreenshot: true),
            decisionSummary: lastDecisionSummary, difficult: repairs > 1)
          let patch = try await timedReasoning(phase: "repair", model: reasoning) {
            try await reasoning.repair(repairRequest)
          }
          try patch.validate(against: plan)
          switch patch.decision {
          case .patch:
            if let lesson = patch.lesson { lessons.append(lesson) }
            // Steps before the cut stay; execution resumes at the first replaced position.
            let from = patch.fromStepId ?? step.id
            let cut = plan.steps.firstIndex { $0.id == from } ?? index
            plan = plan.applying(patch, currentStepId: step.id)
            index = min(cut, plan.steps.count)
            let kept = Set(plan.steps.prefix(cut).map(\.id))
            completed = completed.filter { kept.contains($0) }
          case .done:
            // System 2 sees the goal already reached (the check was only unsure): success.
            logger.notice("repair: goal already reached")
            return await finish(.succeeded, started: started, plan: plan)
          case .ask:
            return await finish(.needsInput(patch.question ?? ""), started: started, plan: plan)
          case .abort:
            return await finish(.failed(patch.reason ?? text.aborted), started: started, plan: plan)
          }
        }
      }
      return await finish(.succeeded, started: started, plan: plan)
    } catch is CancellationError {
      return await finish(.stopped, started: started, plan: plan)
    } catch {
      if Task.isCancelled { return await finish(.stopped, started: started, plan: plan) }
      return await finish(.failed(String(describing: error)), started: started, plan: plan)
    }
  }

  private func finish(_ outcome: TaskOutcome, started: ContinuousClock.Instant, plan: Plan?) async -> TaskResult {
    let elapsed = ContinuousClock.now - started
    stats.durationSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    stats.succeeded = outcome == .succeeded
    stats.outcome = outcome.label
    await logEntry(.task, detail: outcome.label, stats: stats)
    let noted = await saveNotes(outcome)
    let status: AgentStatus =
      switch outcome {
      case .succeeded: AgentStatus(phase: .done, activity: text.done, target: noted > 0 ? text.remembered : nil)
      case .stopped: AgentStatus(phase: .stopped, activity: text.stopped)
      case .declined: AgentStatus(phase: .stopped, activity: text.declined)
      case .failed(let why): AgentStatus(phase: .failed, activity: text.failed, target: why)
      case .needsInput(let q): AgentStatus(phase: .needsInput, activity: text.question, target: q, mind: .system2)
      }
    await deps.presenter.update(status)
    logger.info("task \(self.taskId) \(outcome.label)")
    return TaskResult(outcome: outcome, stats: stats, plan: plan, answer: shownAnswer)
  }

  // MARK: - One step

  enum StepResult: Equatable {
    case done
    case escalate(EscalationReason)
    case declined
    case failed(String)
  }

  private func runStep(_ step: Step) async throws -> StepResult {
    logger.info("step \(step.id): \(step.intent)")
    switch step.action.kind {
    case .wait:
      await deps.presenter.update(AgentStatus(phase: .acting, activity: text.waiting, target: step.intent, mind: .system1))
      try await sleep(.milliseconds(Int((step.action.seconds ?? 1) * 1000)))
      return .done
    case .openApp, .openURL:
      return try await runSystemStep(step)
    case .generate:
      return try await runGenerateStep(step)
    case .show:
      shownAnswer = step.action.text
      await deps.presenter.showAnswer(step.action.text ?? "")
      return .done
    case .terminal:
      return try await runTerminalStep(step)
    default:
      return try await runUIStep(step)
    }
  }

  // MARK: - Generated text

  struct MissingGeneratedText: Error, CustomStringConvertible {
    let name: String
    var description: String { "no generated text named \(name)" }
  }

  /// Replaces `{{name}}` in a step's text and value with what a `generate` step wrote.
  func fillingGenerated(_ step: Step) throws -> Step {
    guard step.action.kind != .generate else { return step }
    var step = step
    step.action.text = try fill(step.action.text)
    step.action.value = try fill(step.action.value)
    return step
  }

  private func fill(_ text: String?) throws -> String? {
    guard var text, text.contains("{{") else { return text }
    while let open = text.range(of: "{{"), let close = text.range(of: "}}", range: open.upperBound..<text.endIndex) {
      let name = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
      guard let value = generated[name] else { throw MissingGeneratedText(name: name) }
      text.replaceSubrange(open.lowerBound..<close.upperBound, with: value)
    }
    return text
  }

  /// A `generate` step: reads the window's text (and a screenshot when allowed) and lets the
  /// reasoning model write what the step asks for. Nothing on screen changes, so no post-check.
  private func runGenerateStep(_ step: Step) async throws -> StepResult {
    guard let model = deps.reasoning ?? deps.planner else { return .failed("no model to write text") }
    await deps.presenter.update(
      AgentStatus(phase: .acting, activity: text.activity(for: step.action), target: step.intent, mind: .system2))
    guard let app = await activeApp() else { return .failed(text.noApp) }
    let observation = try await deps.perceiver.observe(app, includeScreenshot: canUseImages)
    if observation.blocked { return .failed(text.blocked(app)) }
    let request = GenerationRequest(
      instruction: step.action.text ?? "", userRequest: stats.request, app: app.displayName,
      windowTitle: observation.windowTitle, content: Self.readableText(observation.snapshot),
      screenshot: observation.screenshot?.image, locale: settings.language)
    let written = try await timedReasoning(phase: "generate", model: model) {
      try await model.generate(request)
    }
    let name = (step.action.value ?? "text").trimmingCharacters(in: .whitespaces)
    generated[name] = written.trimmingCharacters(in: .whitespacesAndNewlines)
    await logEntry(.reasoning, stepId: step.id, reason: "generated", detail: "\(name): \(written.count) characters")
    return .done
  }

  private func runCalendarRead(_ request: String, front: AppRef?) async throws -> TaskOutcome? {
    guard let model = deps.reasoning ?? deps.planner, !RiskyRequest.matches(request),
      CalendarRead.mayNeedCalendar(request) || earlier.last.map(CalendarRead.mayNeedCalendar) == true
    else { return nil }
    let applies = try? await CalendarRead.applies(to: request, earlier: earlier, decision: deps.decision)
    try Task.checkCancellation()
    guard applies == true else { return nil }
    stats.decisionCalls += 1
    await deps.presenter.update(AgentStatus(phase: .acting, activity: text.readingCalendar, mind: .system2))

    let bundle = CalendarRead.bundleID
    let app = if let front, front.bundleId == bundle { front } else { await deps.perceiver.runningApp(bundleId: bundle) }
    var observation: AppObservation?
    if let app {
      observation = try await deps.perceiver.observe(app, includeScreenshot: settings.sendScreenshots)
    }
    if observation?.blocked == true, let app { return .failed(text.blocked(app)) }
    if observation?.windowId == nil {
      try Task.checkCancellation()
      let report = try await deps.actuator.execute(
        ActionCommand(action: .openApp(bundleId: bundle), app: nil, windowId: nil, target: .none,
                      activate: !settings.workInBackground))
      await logEntry(.action, stepId: "calendar", detail: "open_app via \(report.route)")
      guard let app = report.app, app.bundleId == bundle else { return .failed(text.noApp) }
      observation = try await deps.perceiver.observe(app, includeScreenshot: settings.sendScreenshots)
    }
    guard var view = observation else { return .failed(text.noApp) }
    let now = Date()
    var notes: [String] = []
    let maxReads = 5
    for read in 1...maxReads {
      try Task.checkCancellation()
      if view.blocked { return .failed(text.blocked(view.app)) }
      guard let window = view.windowId else { return .failed(text.noApp) }
      let input = CalendarReadRequest(
        request: request, earlier: earlier, now: now, timezone: TimeZone.current.identifier, locale: settings.language,
        windowTitle: view.windowTitle, content: Self.readableText(view.snapshot), screenshot: view.screenshot?.image,
        earlierObservations: notes)
      let reply: CalendarReadReply
      do {
        reply = try await timedReasoning(phase: "calendar-read", model: model) { try await model.readCalendar(input) }
      } catch GenerationError.unsupported {
        return nil
      }
      try Task.checkCancellation()
      let action: Action
      switch reply.next {
      case .answer, .unavailable:
        let answer = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return .failed(text.calendarUnreadable) }
        shownAnswer = answer
        await deps.presenter.showAnswer(answer)
        return .succeeded
      case .scrollUp: action = Action(kind: .scroll, direction: .up)
      case .scrollDown: action = Action(kind: .scroll, direction: .down)
      case .earlier: action = .key("cmd+left")
      case .later: action = .key("cmd+right")
      case .week: action = .key("cmd+2")
      case .today: action = .key("cmd+t")
      }
      guard read < maxReads else { break }
      let dateTarget = switch reply.next {
      case .earlier, .later: CalendarRead.dateTarget(reply.date ?? "", in: view.snapshot)
      default: nil as ResolvedTarget?
      }
      let report = try await deps.actuator.execute(
        ActionCommand(action: dateTarget == nil ? action : .press, app: view.app, windowId: window,
                      target: dateTarget ?? .none))
      await logEntry(.action, stepId: "calendar", detail: "\(reply.next.rawValue) via \(report.route)")
      guard report.dispatched else { break }
      try await sleep(.milliseconds(250))
      let next = try await deps.perceiver.observe(view.app, includeScreenshot: settings.sendScreenshots)
      if !next.blocked, next.snapshot?.elements == view.snapshot?.elements,
        next.screenshot?.image.data == view.screenshot?.image.data
      { break }
      notes.append(reply.text)
      view = next
    }
    return .failed(text.calendarUnreadable)
  }

  // MARK: - Terminal

  /// A `terminal` step: a small agent loop. The model proposes one command at a time; commands
  /// that only read run at once, commands that change something wait for the user's OK in the
  /// pill, forbidden ones never run (the model hears why and may take another way). The output
  /// goes back to the model until it reports the goal reached; its summary is shown in the pill
  /// (or kept as `{{value}}` for later steps).
  private func runTerminalStep(_ step: Step) async throws -> StepResult {
    guard let shell = deps.shell, let model = deps.reasoning ?? deps.planner else {
      return .failed(text.terminalUnavailable)
    }
    let directory =
      await deps.terminalDirectory?() ?? FileManager.default.homeDirectoryForCurrentUser.path
    let goal = step.action.text ?? step.intent
    var history: [TerminalTurn] = []
    for turn in 0..<Self.terminalTurns {
      try Task.checkCancellation()
      await deps.presenter.update(
        AgentStatus(phase: .planning, activity: text.activity(for: step.action), target: goal, mind: .system2))
      let request = TerminalRequest(
        goal: goal, userRequest: stats.request, directory: directory, frontmostApp: await activeApp()?.displayName,
        history: history, locale: settings.language, turnsLeft: Self.terminalTurns - turn, earlier: earlier)
      let move = try await timedReasoning(phase: "terminal", model: model) {
        try await model.nextTerminalMove(request)
      }
      if move.isDone {
        let summary = (move.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        await logEntry(.reasoning, stepId: step.id, reason: "terminal-done", detail: summary)
        if let name = step.action.value?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
          generated[name] = summary
        }
        // Always shown: the user should see what changed in their files.
        if !summary.isEmpty {
          shownAnswer = summary
          await deps.presenter.showAnswer(summary)
        }
        return .done
      }
      let command = move.command ?? ""
      let safety = await CommandClassifier.judge(
        command, purpose: move.purpose, directory: directory, decision: deps.decision)
      switch safety {
      case .refuse(let reason):
        await logEntry(.action, stepId: step.id, reason: "refused", detail: "\(reason): \(command)")
        history.append(TerminalTurn(purpose: move.purpose, command: command, outcome: .refused("forbidden: \(reason)")))
        continue
      case .confirm(let reason):
        await deps.presenter.update(
          AgentStatus(phase: .confirming, activity: text.confirm, target: move.purpose, mind: .system1))
        guard await deps.presenter.confirmCommand(text.commandPrompt(move.purpose, command, reason)) else {
          await logEntry(.action, stepId: step.id, reason: "declined", detail: command)
          return .declined
        }
      case .auto:
        break
      }
      try Task.checkCancellation()
      await deps.presenter.update(
        AgentStatus(phase: .acting, activity: "$ " + Self.shortCommand(command), target: move.purpose, mind: .system1))
      let result = try await shell.run(command, directory: directory, timeout: .seconds(120))
      await logEntry(
        .action, stepId: step.id, reason: result.exitCode == 0 ? nil : "exit \(result.exitCode)",
        detail: "$ \(command) → \(result.output.count) characters")
      history.append(TerminalTurn(purpose: move.purpose, command: command, outcome: .ran(result)))
    }
    return .failed(text.terminalTooLong)
  }

  static func shortCommand(_ command: String) -> String {
    let line = command.split(separator: "\n").first.map(String.init) ?? command
    return line.count > 60 ? String(line.prefix(60)) + "…" : line
  }

  /// The window's text in reading order: labels and values, consecutive repeats dropped, at most
  /// `limit` characters.
  static func readableText(_ snapshot: DriverSnapshotResult?, limit: Int = 24_000) -> [String] {
    guard let snapshot else { return [] }
    var lines: [String] = []
    var total = 0
    for element in snapshot.elements {
      for raw in [element.label, element.value] {
        guard let raw else { continue }
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count > 1, line != lines.last else { continue }
        total += line.count
        guard total <= limit else { return lines }
        lines.append(line)
      }
    }
    return lines
  }

  /// open_app / open_url: no grounding; act, then verify.
  private func runSystemStep(_ step: Step) async throws -> StepResult {
    if step.risk == .irreversible {
      await deps.presenter.update(AgentStatus(phase: .confirming, activity: text.confirm, target: step.intent))
      guard await deps.presenter.confirm(text.confirmPrompt(step)) else { return .declined }
    }
    var attempt = 0
    while true {
      try Task.checkCancellation()
      attempt += 1
      await deps.presenter.update(AgentStatus(phase: .acting, activity: text.activity(for: step.action), target: text.target(for: step), mind: .system1))
      do {
        let activate = !settings.workInBackground || isLastStep
        let report = try await deps.actuator.execute(
          ActionCommand(action: step.action, app: currentApp, windowId: nil, target: .none, activate: activate))
        await logEntry(.action, stepId: step.id, detail: "\(step.action.kind.rawValue) via \(report.route)")
        if let app = report.app { currentApp = app } else if let front = await deps.perceiver.frontmostApp() { currentApp = front }
      } catch let error as ActuationError {
        await logEntry(.action, stepId: step.id, reason: "error", detail: error.description)
        return .failed(error.description)
      }
      switch try await postCheck(step, attempt: attempt) {
      case .done: return .done
      case .retry: continue
      case .escalate(let reason): return .escalate(reason)
      case .wait: continue  // not produced by postCheck
      }
    }
  }

  private func runUIStep(_ step: Step) async throws -> StepResult {
    var attempt = 0
    // An earlier attempt acted and was judged unmet: its result may have appeared since.
    var actedBefore = false
    while true {
      try Task.checkCancellation()
      attempt += 1
      guard let app = await activeApp() else {
        return .failed(text.noApp)
      }
      currentApp = app
      await deps.presenter.update(AgentStatus(phase: .checking, activity: text.looking, target: text.target(for: step), mind: .system1))
      var observation = try await deps.perceiver.observe(app, includeScreenshot: false)
      if observation.blocked { return .failed(text.blocked(app)) }

      // Before the action: grounding, risk, precondition in one call.
      let wantsElement = step.action.kind.needsElement || (step.action.kind == .scroll && step.target != nil)
      let candidates = (wantsElement ? observation.snapshot : nil).map {
        deps.candidates.build(
          from: $0, target: step.target, excludingPid: deps.ownPid,
          limit: min(settings.maxCandidates, deps.decision.capabilities.maxChoiceOptions - 1))
      }
      let outline = observation.snapshot.map { deps.candidates.outline(of: $0, excludingPid: deps.ownPid, limit: 40) } ?? []
      let axThin = wantsElement && (candidates?.candidates.isEmpty ?? true)
      if axThin, canUseImages {
        observation = try await deps.perceiver.observe(app, includeScreenshot: true)
      }
      let pre = StateComposer.preCheck(
        step: step, observation: observation, candidates: candidates, outline: outline, alreadyDoneCheck: actedBefore)
      let r1 = try await decide(pre.request, step: step, phase: "pre")
      if actedBefore, let done = r1[StateComposer.QuestionID.postcondition]?.yesProbability,
        done >= policy.thresholds.postcondition
      {
        return .done
      }

      var target: ResolvedTarget = .none
      if wantsElement {
        let verdict: EscalationPolicy.Grounding =
          axThin ? .uncertain(.noMatchingElement)
          : policy.judgeGrounding(r1[StateComposer.QuestionID.grounding], noneLabel: StateComposer.noneLabel)
        switch verdict {
        case .accept(let id):
          guard let candidate = candidates?.candidate(id), let snapshotId = observation.snapshot?.snapshotId else {
            return .escalate(.noMatchingElement)
          }
          target = .element(snapshotId: snapshotId, element: candidate.element)
        case .uncertain(let reason):
          // §6.4: first a box on the screenshot, then System 2.
          guard let point = try await locateByBox(step, app: app, observation: observation) else {
            return .escalate(reason)
          }
          target = .point(point)
        }
      }

      if !policy.preconditionHolds(r1[StateComposer.QuestionID.precondition]?.yesProbability) {
        return .escalate(.preconditionFailed)
      }
      if policy.needsConfirmation(planRisk: step.risk, riskProbability: r1[StateComposer.QuestionID.risk]?.yesProbability) {
        await deps.presenter.update(AgentStatus(phase: .confirming, activity: text.confirm, target: step.intent))
        guard await deps.presenter.confirm(text.confirmPrompt(step)) else { return .declined }
      }

      // Act.
      try Task.checkCancellation()
      await deps.presenter.update(AgentStatus(phase: .acting, activity: text.activity(for: step.action), target: text.target(for: step, resolved: target), mind: .system1))
      if let point = target.centerPoint { await deps.presenter.pointAt(point, click: false, windowId: observation.windowId) }
      var outcomeUnknown = false
      do {
        let report = try await deps.actuator.execute(
          ActionCommand(action: step.action, app: app, windowId: observation.windowId, target: target))
        await logEntry(.action, stepId: step.id, detail: "\(step.action.kind.rawValue) via \(report.route)")
        if let point = target.centerPoint { await deps.presenter.pointAt(point, click: true, windowId: observation.windowId) }
      } catch let error as ActuationError {
        await logEntry(.action, stepId: step.id, reason: "error", detail: error.description)
        if error.mayHaveDispatched {
          // §8.11: never blindly repeat; check what happened instead.
          outcomeUnknown = true
        } else if case .refused(code: DriverRefusalCode.staleElement.rawValue, _, _) = error,
          attempt < policy.thresholds.maxAttempts
        {
          continue
        } else {
          return .escalate(.actionFailed)
        }
      }

      actedBefore = true
      switch try await postCheck(step, attempt: attempt, retryable: !outcomeUnknown) {
      case .done: return .done
      case .retry: continue
      case .escalate(let reason): return .escalate(outcomeUnknown && reason == .postconditionFailed ? .actionOutcomeUnknown : reason)
      case .wait: continue
      }
    }
  }

  /// Polls after an action until the step is judged done, to be retried, or escalated.
  private func postCheck(_ step: Step, attempt: Int, retryable: Bool = true) async throws -> EscalationPolicy.PostAction {
    var uncertainWaits = 0
    let loadingDeadline = ContinuousClock.now.advanced(by: .seconds(10))
    let navigates = step.action.kind == .openURL || step.action.kind == .openApp
    let lookDeadline = ContinuousClock.now.advanced(by: .seconds(5))
    let recheckDelay = Duration.seconds(min(max(settings.settleDelay, 0), 0.25))
    // What the previous check saw. A screen that still changes between two checks is still
    // loading, whatever System 1 says about the single picture it saw.
    var previousView: [String]?
    while true {
      try Task.checkCancellation()
      await deps.presenter.update(AgentStatus(phase: .checking, activity: text.verifying, target: text.target(for: step), mind: .system1))
      guard let app = await activeApp() else { return .escalate(.postconditionFailed) }
      // System 1 judges the result from a screenshot as well as the element outline: the outline
      // misses what is only drawn (web pages, canvases, loaded content).
      var observation = try await deps.perceiver.observe(
        app, includeScreenshot: canUseImages && settings.postCheckScreenshot)
      if observation.blocked { return .escalate(.postconditionFailed) }
      // Thin AX (canvas, some Electron apps): judge from the picture instead.
      if observation.screenshot == nil, (observation.snapshot?.elements.count ?? 0) < 3, canUseImages {
        observation = try await deps.perceiver.observe(app, includeScreenshot: true)
      }
      let outline = observation.snapshot.map { deps.candidates.outline(of: $0, excludingPid: deps.ownPid, limit: 60) } ?? []
      let view = [observation.windowTitle ?? observation.snapshot?.windowTitle ?? ""] + outline
      let stillChanging = previousView.map { $0 != view } ?? false
      previousView = view
      let request = StateComposer.postCheck(step: step, observation: observation, outline: outline)
      let r2 = try await decide(request, step: step, phase: "post")
      let nextChoice: String? = if case .choice(let c, _, _)? = r2[StateComposer.QuestionID.next] { c } else { nil }
      let doneProbability: Double? =
        if case .choice(_, _, let p)? = r2[StateComposer.QuestionID.next] { p["done"] } else { nil }
      let isRetryable = retryable && Self.mayRepeat(step)
      let verdict = policy.judgePostAction(
        postcondition: r2[StateComposer.QuestionID.postcondition]?.yesProbability,
        anomaly: r2[StateComposer.QuestionID.anomaly]?.yesProbability, next: nextChoice,
        attempt: attempt, waits: uncertainWaits, retryable: isRetryable, nextDoneProbability: doneProbability,
        intent: r2[StateComposer.QuestionID.intent]?.yesProbability,
        loadingWindowOpen: ContinuousClock.now < loadingDeadline,
        settles: step.action.kind != .scroll,
        maxAttempts: step.action.kind == .scroll ? max(policy.thresholds.maxAttempts, 5) : nil,
        keepLooking: navigates && ContinuousClock.now < lookDeadline)
      let loadingOpen = ContinuousClock.now < loadingDeadline
      let unmet = verdict == .retry || verdict == .escalate(.postconditionFailed)
      if verdict == .wait || (unmet && stillChanging && loadingOpen) {
        if nextChoice != "wait" && !stillChanging { uncertainWaits += 1 }
        try await sleep(recheckDelay)
        continue
      }
      return verdict
    }
  }

  /// Whether a step may be sent again when its postcondition looks unmet. Typing, shortcuts and
  /// menu commands are not idempotent: a second cmd+w closed a second Chrome tab after the first
  /// one had worked but the check could not see it (§8.11: never blindly repeat). Those escalate
  /// instead, so the reasoning model looks at the screen.
  static func mayRepeat(_ step: Step) -> Bool {
    guard step.risk != .irreversible else { return false }
    switch step.action.kind {
    case .type, .key, .menu, .openURL: return false
    default: return true
    }
  }

  private func activeApp() async -> AppRef? {
    if let currentApp { return currentApp }
    return await deps.perceiver.frontmostApp()
  }

  private var canUseImages: Bool {
    settings.sendScreenshots && deps.decision.capabilities.supportsImages
  }

  private func locateByBox(_ step: Step, app: AppRef, observation: AppObservation) async throws -> DriverPoint? {
    guard canUseImages, deps.decision.capabilities.supports(.box(imageRef: "")) else { return nil }
    let withShot =
      observation.screenshot != nil ? observation : try await deps.perceiver.observe(app, includeScreenshot: true)
    guard let request = StateComposer.boxCheck(step: step, observation: withShot), let shot = withShot.screenshot else {
      return nil
    }
    let result = try await decide(request, step: step, phase: "box")
    guard let box = policy.acceptBox(result[StateComposer.QuestionID.box]) else { return nil }
    return shot.point(for: box)
  }

  // MARK: - Model calls (counted and logged)

  private func decide(_ request: DecisionRequest, step: Step, phase: String) async throws -> DecisionResult {
    let model = deps.decision
    let result = try await model.decide(request)
    stats.decisionCalls += 1
    lastDecisionSummary = StateComposer.summarize(result)
    for image in request.images { await deps.log?.store(image, taskId: taskId) }
    let ms = Double(result.latency.components.seconds) * 1000 + Double(result.latency.components.attoseconds) / 1e15
    logger.info("decision \(phase) \(step.id) \(Int(ms)) ms: \(self.lastDecisionSummary.joined(separator: "; "))")
    await deps.log?.append(
      DecisionLogEntry(
        taskId: taskId, kind: .decision, stepId: step.id, phase: phase, role: .decision,
        provider: model.descriptor.provider, modelId: model.descriptor.modelId,
        answeredBy: result.answeredBy, latencyMs: ms, stateHash: stableHash(request.state),
        state: request.state, imageRefs: request.images.map(\.ref), questions: request.questions,
        answers: result.answers, inputTokens: result.usage?.inputTokens))
    return result
  }

  private func timedReasoning<T: Sendable>(
    phase: String, model: any ReasoningModel, _ body: () async throws -> T
  ) async throws -> T {
    let start = ContinuousClock.now
    let value = try await body()
    let elapsed = ContinuousClock.now - start
    stats.reasoningCalls += 1
    let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    await deps.log?.append(
      DecisionLogEntry(
        taskId: taskId, kind: .reasoning, phase: phase, role: .reasoning,
        provider: model.descriptor.provider, modelId: model.descriptor.modelId, latencyMs: ms))
    return value
  }

  private func reasoningContext(includeScreenshot: Bool) async throws -> ReasoningContext {
    // During a task the app it works in, which may be behind the user's app (repairs).
    let front = await activeApp()
    let apps = await deps.perceiver.runningAppNames()
    var context = ReasoningContext(
      frontmostApp: front?.displayName, runningApps: apps, locale: settings.language)
    context.memories = await memoryNotes(app: front?.displayName)
    context.earlier = earlier
    guard let front, front.pid != deps.ownPid else { return context }
    let observation = try await deps.perceiver.observe(front, includeScreenshot: includeScreenshot && settings.sendScreenshots)
    guard !observation.blocked else { return context }
    context.windowTitle = observation.windowTitle ?? observation.snapshot?.windowTitle
    context.visibleElements = observation.snapshot.map { deps.candidates.outline(of: $0, excludingPid: deps.ownPid, limit: 80) } ?? []
    context.screenshot = observation.screenshot?.image
    return context
  }

  /// The memory's notes for the current request (empty before a request is known).
  private func memoryNotes(app: String?) async -> [String] {
    guard let memory = deps.memory, !stats.request.isEmpty else { return [] }
    return await memory.relevant(to: stats.request, app: app)
  }

  /// Writes what this task taught to the memory. Returns the number of new notes.
  private func saveNotes(_ outcome: TaskOutcome) async -> Int {
    guard let memory = deps.memory else { return 0 }
    var texts: [String] = []
    if outcome != .stopped { texts += noteRequests }
    if outcome == .succeeded { texts += lessons }
    var added = 0
    for text in texts where await memory.add(text, app: currentApp?.displayName) {
      added += 1
      logger.notice("remembered a note (\(text.count) characters)")
      await logEntry(.reasoning, reason: "remembered", detail: text)
    }
    return added
  }

  private func logEntry(
    _ kind: DecisionLogEntry.Kind, stepId: String? = nil, reason: String? = nil, detail: String? = nil,
    stats: TaskStats? = nil
  ) async {
    await deps.log?.append(DecisionLogEntry(taskId: taskId, kind: kind, stepId: stepId, reason: reason, detail: detail, stats: stats))
  }
}

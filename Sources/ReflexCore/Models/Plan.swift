import Foundation

/// The plan System 2 compiles from a request (HANDOFF §6.2). This is *our* schema; the
/// reasoning adapters are responsible for making a model produce it.
public struct Plan: Codable, Sendable, Equatable {
  public var goal: String
  public var steps: [Step]
  /// Facts the user asked Reflex to keep for later tasks ("merk dir …"); saved to the agent's
  /// memory when the task ends. Nil or empty in most plans.
  public var remember: [String]?

  public init(goal: String, steps: [Step], remember: [String]? = nil) {
    self.goal = goal
    self.steps = steps
    self.remember = remember
  }
}

public struct Step: Codable, Sendable, Equatable, Identifiable {
  public var id: String
  /// Human-readable purpose, shown in the status pill ("Neue Notiz anlegen").
  public var intent: String
  public var action: Action
  /// Which UI element the action is about. Nil for app-level actions (open_app, key, menu, wait).
  public var target: TargetSpec?
  /// What must hold before acting. Empty or "—" means no check.
  public var precondition: String?
  /// How to recognise success afterwards. Asked to System 1 after the action.
  public var postcondition: String
  public var risk: Risk

  public init(
    id: String, intent: String, action: Action, target: TargetSpec? = nil,
    precondition: String? = nil, postcondition: String, risk: Risk = .none
  ) {
    self.id = id
    self.intent = intent
    self.action = action
    self.target = target
    self.precondition = precondition
    self.postcondition = postcondition
    self.risk = risk
  }

  /// The precondition as a question, or nil when the plan states none.
  public var effectivePrecondition: String? {
    guard let text = precondition?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty, !["—", "-", "–", "none", "keine"].contains(text.lowercased())
    else { return nil }
    return text
  }
}

public enum Risk: String, Codable, Sendable, Equatable, CaseIterable {
  case none
  case reversible
  /// Send, delete, pay, publish, submit a form: always needs the user's confirmation.
  case irreversible
}

/// What a step should act on, described for the grounding question.
public struct TargetSpec: Codable, Sendable, Equatable {
  public var description: String
  /// An AX role such as `AXButton`, used for pre-sorting candidates.
  public var roleHint: String?
  /// Words that likely appear in the element's title, description, value or help.
  public var textHints: [String]?

  public init(description: String, roleHint: String? = nil, textHints: [String]? = nil) {
    self.description = description
    self.roleHint = roleHint
    self.textHints = textHints
  }
}

public enum ActionKind: String, Codable, Sendable, Equatable, CaseIterable {
  case openApp = "open_app"
  case press
  case type
  case setValue = "set_value"
  case key
  case scroll
  case menu
  case openURL = "open_url"
  case wait
  /// Write text with a language model from what is on screen (summarize, translate, draft);
  /// `text` is the instruction, `value` the name later steps use as `{{name}}`.
  case generate
  /// Show `text` to the user in the status pill (an answer, a summary to read); may contain
  /// `{{name}}`.
  case show
  /// Reach a goal with shell commands (files and folders: tidy up, rename, find, convert);
  /// `text` is the goal, `value` an optional name for the summary (`{{name}}`). Runs as a small
  /// agent loop; commands that change something need the user's OK.
  case terminal
  /// One local UI objective whose action and target System 1 chooses.
  case delegate

  /// Whether the action is aimed at one element (and therefore needs grounding).
  public var needsElement: Bool {
    switch self {
    case .press, .type, .setValue: true
    case .scroll, .openApp, .key, .menu, .openURL, .wait, .generate, .show, .terminal, .delegate: false
    }
  }
}

public enum ScrollDirection: String, Codable, Sendable, Equatable {
  case up, down, left, right
  /// Internal only (not offered to the models): scroll the target element into view
  /// (`AXScrollToVisible`) before acting on it.
  case intoView = "into_view"
}

/// One action. A flat record (kind + the fields that kind needs), which is also the shape the
/// reasoning model is asked to produce. `validate()` checks the per-kind required fields.
public struct Action: Codable, Sendable, Equatable {
  public var kind: ActionKind
  /// `open_app`: bundle identifier, e.g. `com.apple.Notes`.
  public var bundleId: String?
  /// `open_app`: display name, used when no bundle id is known.
  public var appName: String?
  /// `type`: the text to insert. `\n` starts a new line.
  public var text: String?
  /// `set_value`: the new value.
  public var value: String?
  /// `key`: a chord such as `cmd+n`, `return`, `cmd+shift+s`.
  public var keys: String?
  /// `menu`: the menu path from the menu bar, e.g. `["Ablage", "Neue Notiz"]`.
  public var path: [String]?
  /// `scroll`: direction (default down) and number of pages (default 1).
  public var direction: ScrollDirection?
  public var amount: Int?
  /// `open_url`: absolute URL.
  public var url: String?
  /// `wait`: seconds to wait (default 1).
  public var seconds: Double?

  public init(
    kind: ActionKind, bundleId: String? = nil, appName: String? = nil, text: String? = nil,
    value: String? = nil, keys: String? = nil, path: [String]? = nil,
    direction: ScrollDirection? = nil, amount: Int? = nil, url: String? = nil,
    seconds: Double? = nil
  ) {
    self.kind = kind
    self.bundleId = bundleId
    self.appName = appName
    self.text = text
    self.value = value
    self.keys = keys
    self.path = path
    self.direction = direction
    self.amount = amount
    self.url = url
    self.seconds = seconds
  }

  public static func openApp(bundleId: String) -> Action { Action(kind: .openApp, bundleId: bundleId) }
  public static let press = Action(kind: .press)
  public static func type(_ text: String) -> Action { Action(kind: .type, text: text) }
  public static func key(_ chord: String) -> Action { Action(kind: .key, keys: chord) }
  public static func menu(_ path: [String]) -> Action { Action(kind: .menu, path: path) }

  public func validate() throws(PlanValidationError) {
    func require(_ present: Bool, _ field: String) throws(PlanValidationError) {
      if !present { throw .missingField(kind: kind.rawValue, field: field) }
    }
    switch kind {
    case .openApp: try require(nonEmpty(bundleId) || nonEmpty(appName), "bundleId|appName")
    case .press, .delegate: break
    case .type: try require(text != nil, "text")
    case .setValue: try require(value != nil, "value")
    case .key: try require(nonEmpty(keys), "keys")
    case .menu: try require(!(path ?? []).isEmpty, "path")
    case .scroll: break
    case .openURL:
      try require(nonEmpty(url), "url")
      if let url, URL(string: url)?.scheme == nil { throw .invalidValue(field: "url", value: url) }
    case .wait: if let seconds, !(0...60).contains(seconds) {
      throw .invalidValue(field: "seconds", value: String(seconds))
    }
    case .generate:
      try require(nonEmpty(text), "text")
      try require(nonEmpty(value), "value")
    case .show, .terminal:
      try require(nonEmpty(text), "text")
    }
  }

  private func nonEmpty(_ s: String?) -> Bool { !(s ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
}

public enum PlanValidationError: Error, Equatable, Sendable, CustomStringConvertible {
  case empty
  case duplicateStepId(String)
  case missingField(kind: String, field: String)
  case invalidValue(field: String, value: String)
  case missingTarget(stepId: String)
  case unknownStep(String)

  public var description: String {
    switch self {
    case .empty: "plan has no steps"
    case .duplicateStepId(let id): "duplicate step id \(id)"
    case .missingField(let kind, let field): "action \(kind) needs field \(field)"
    case .invalidValue(let field, let value): "invalid \(field): \(value)"
    case .missingTarget(let id): "step \(id) acts on an element but has no target"
    case .unknownStep(let id): "unknown step id \(id)"
    }
  }
}

extension Plan {
  /// Structural checks a model's output must pass before we run it.
  public func validate() throws(PlanValidationError) {
    // A plan may only note something ("merk dir, dass …") and do nothing else.
    guard !steps.isEmpty || !(remember ?? []).isEmpty else { throw .empty }
    var seen = Set<String>()
    for step in steps {
      guard seen.insert(step.id).inserted else { throw .duplicateStepId(step.id) }
      try step.action.validate()
      if step.action.kind.needsElement, step.target == nil { throw .missingTarget(stepId: step.id) }
    }
  }
}

/// System 2's answer to an escalation (HANDOFF §6.1): replace the rest of the plan, ask the
/// user, or give up.
public struct PlanPatch: Codable, Sendable, Equatable {
  public enum Decision: String, Codable, Sendable {
    /// Replace the step `fromStepId` and everything after it with `steps`.
    case patch
    /// The user's goal is already reached on screen; the task ends as a success.
    case done
    /// Ask the user `question`; the task stops until they answer with a new request.
    case ask
    /// Stop the task, `reason` says why.
    case abort
  }

  public var decision: Decision
  public var fromStepId: String?
  public var steps: [Step]?
  public var question: String?
  public var reason: String?
  /// What the failure taught that will matter again (which app a name means, where a control
  /// is). Saved to the agent's memory once the task succeeds with this patch.
  public var lesson: String?

  public init(
    decision: Decision, fromStepId: String? = nil, steps: [Step]? = nil, question: String? = nil,
    reason: String? = nil, lesson: String? = nil
  ) {
    self.decision = decision
    self.fromStepId = fromStepId
    self.steps = steps
    self.question = question
    self.reason = reason
    self.lesson = lesson
  }

  public func validate(against plan: Plan) throws(PlanValidationError) {
    switch decision {
    case .patch:
      guard let steps, !steps.isEmpty else { throw .missingField(kind: "patch", field: "steps") }
      if let fromStepId, !plan.steps.contains(where: { $0.id == fromStepId }) {
        throw .unknownStep(fromStepId)
      }
      try Plan(goal: plan.goal, steps: steps).validate()
    case .ask:
      guard !(question ?? "").isEmpty else { throw .missingField(kind: "ask", field: "question") }
    case .abort, .done:
      break
    }
  }
}

extension Plan {
  /// Applies a `patch` decision. Steps before `fromStepId` stay; it and the rest are replaced.
  /// Without `fromStepId` the new steps are appended after `currentStepId`'s predecessors, i.e.
  /// replace from the current step. Ids of new steps that collide with kept ones get a suffix.
  public func applying(_ patch: PlanPatch, currentStepId: String) -> Plan {
    guard patch.decision == .patch, let newSteps = patch.steps else { return self }
    let from = patch.fromStepId ?? currentStepId
    let cut = steps.firstIndex { $0.id == from } ?? steps.count
    let kept = Array(steps[..<cut])
    var used = Set(kept.map(\.id))
    var renamed: [Step] = []
    for var step in newSteps {
      var id = step.id
      var n = 2
      while used.contains(id) {
        id = "\(step.id)-\(n)"
        n += 1
      }
      step.id = id
      used.insert(id)
      renamed.append(step)
    }
    return Plan(goal: goal, steps: kept + renamed)
  }
}

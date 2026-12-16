import AIComputerDriverKit
import Foundation

/// Builds the `state` text and the bundled questions for System 1 (HANDOFF §6.1, §6.5).
/// Pure, so the wording is testable and stable for the decision log.
public enum StateComposer {
  public static let noneLabel = "none"

  public enum QuestionID {
    public static let grounding = "grounding"
    public static let risk = "risk"
    public static let precondition = "precondition"
    public static let box = "box"
    public static let postcondition = "postcondition"
    public static let anomaly = "anomaly"
    public static let next = "next"
    public static let intent = "intent"
    public static let focus = "focus"
    public static let focusBox = "focus_box"
  }

  public static func actionSummary(_ action: Action) -> String {
    switch action.kind {
    case .openApp: "open app \(action.bundleId ?? action.appName ?? "?")"
    case .delegate: "choose a local UI action"
    case .press: "press the element"
    case .type: "type the text \(quoted(action.text ?? ""))"
    case .setValue: "set the value to \(quoted(action.value ?? ""))"
    case .key: "press the keys \(action.keys ?? "")"
    case .scroll: "scroll \(action.direction?.rawValue ?? "down")"
    case .menu: "choose the menu item \((action.path ?? []).joined(separator: " > "))"
    case .openURL: "open the URL \(action.url ?? "")"
    case .wait: "wait"
    case .generate: "write text: \(quoted(action.text ?? ""))"
    case .show: "show the user: \(quoted(action.text ?? ""))"
    case .terminal: "run shell commands to: \(quoted(action.text ?? ""))"
    }
  }

  static func quoted(_ s: String) -> String {
    let flat = s.replacingOccurrences(of: "\n", with: "⏎")
    return "'\(flat.count > 80 ? String(flat.prefix(80)) + "…" : flat)'"
  }

  static func describe(_ element: DriverElement) -> String {
    var parts = [element.role]
    if let label = element.label, !label.isEmpty { parts.append(quoted(label)) }
    if let value = element.value, !value.isEmpty { parts.append("value " + quoted(value)) }
    return parts.joined(separator: " ")
  }

  /// The common header: app, window, focus, step.
  static func header(_ observation: AppObservation, step: Step) -> [String] {
    var lines: [String] = []
    lines.append("App: \(observation.app.displayName)\(observation.app.bundleId.map { " (\($0))" } ?? "")")
    // The window title is page context: a page's title says nothing about what a field holds.
    if let title = observation.windowTitle ?? observation.snapshot?.windowTitle, !title.isEmpty {
      lines.append("Window title (page context, not the focused field's text): \(quoted(title))")
    }
    lines += FocusedField.lines(observation.focusedElement.map { FocusedField(element: $0) })
    lines.append("Current step: \(step.intent)")
    lines.append("Planned action: \(actionSummary(step.action))")
    if let target = step.target {
      var t = "Target: \(target.description)"
      if let role = target.roleHint { t += " (role \(role))" }
      if let hints = target.textHints, !hints.isEmpty { t += " (text like \(hints.map(quoted).joined(separator: ", ")))" }
      lines.append(t)
    }
    return lines
  }

  // MARK: Before the action

  public struct PreCheck: Sendable {
    public var request: DecisionRequest
    public var candidates: CandidateSet?
  }

  /// Grounding (when the step targets an element and there are candidates), risk, precondition.
  public static func preCheck(
    step: Step, observation: AppObservation, candidates: CandidateSet?, outline: [String],
    alreadyDoneCheck: Bool = false
  ) -> PreCheck {
    var lines = header(observation, step: step)
    if let candidates, !candidates.candidates.isEmpty {
      lines.append("Candidate elements (id: description):")
      lines += candidates.candidates.map { "\($0.id): \($0.label)" }
    } else if !outline.isEmpty {
      lines.append("Visible elements:")
      lines += outline
    }
    if let shot = observation.screenshot { lines.append("Screenshot of the window: \(shot.image.ref)") }

    var questions: [Question] = []
    if let candidates, !candidates.candidates.isEmpty, step.action.kind.needsElement || step.target != nil {
      var options = candidates.candidates.map { ChoiceOption($0.id, $0.label) }
      options.append(ChoiceOption(noneLabel, "None of the listed elements is the target"))
      questions.append(
        Question(
          id: QuestionID.grounding,
          instructions:
            "Which element is the target for the current step (\(step.intent))? Target: \(step.target?.description ?? step.intent). The described position was written before anyone saw the screen and can be wrong: choose the element that serves this purpose, wherever it is.",
          kind: .choice(options)))
    }
    questions.append(
      Question(
        id: QuestionID.risk,
        instructions:
          "Doing the planned action now sends a message, deletes data, pays, publishes, submits a form, downloads or leaves the Mac, or otherwise cannot be undone. Opening a page or following a link only to read it is not risky.",
        kind: .yesNo(whenTrue: "irreversible or externally visible", whenFalse: "harmless or easy to undo")))
    // Scrolling is harmless and repeatable: a precondition judged from an outline that misses the
    // drawn content ("the module list is visible": 0.21 on the open module page) only cost repairs.
    if step.action.kind != .scroll, let pre = step.effectivePrecondition {
      questions.append(Question(id: QuestionID.precondition, instructions: pre, kind: .yesNo()))
    }
    // Before repeating an action: the first try may have worked after the post-check looked
    // (Canvas: "Module" clicked again on the already open module page).
    if alreadyDoneCheck, !step.postcondition.isEmpty {
      questions.append(
        Question(
          id: QuestionID.postcondition,
          instructions: "The goal of the current step is already reached on the screen now: \(step.postcondition)",
          kind: .yesNo()))
    }
    return PreCheck(
      request: DecisionRequest(
        state: lines.joined(separator: "\n"),
        images: observation.screenshot.map { [$0.image] } ?? [], questions: questions),
      candidates: candidates)
  }

  /// Locate the target on the screenshot when AX is thin or the choice was unsure.
  public static func boxCheck(step: Step, observation: AppObservation) -> DecisionRequest? {
    guard let shot = observation.screenshot else { return nil }
    var lines = header(observation, step: step)
    lines.append("Screenshot of the window: \(shot.image.ref)")
    return DecisionRequest(
      state: lines.joined(separator: "\n"), images: [shot.image],
      questions: [
        Question(
          id: QuestionID.box,
          instructions:
            "In \(shot.image.ref), locate: \(step.target?.description ?? step.intent). The described position can be wrong: if it is not there, locate the element that serves the step (\(step.intent)) elsewhere.",
          kind: .box(imageRef: shot.image.ref))
      ])
  }

  // MARK: After the action

  public static let nextOptions = [
    ChoiceOption("done", "The step achieved its goal"),
    ChoiceOption("wait", "The app shows signs of ongoing loading or a transition; check again shortly"),
    ChoiceOption("retry", "The action had no effect and should be tried again"),
    ChoiceOption("escalate", "Something unexpected happened; the plan needs to be rethought"),
  ]

  static let anomalyQuestion =
    "An unexpected dialog, alert, error message or permission prompt is visible. Ordinary loading after the action is expected."
  /// Asked when the first look reported an anomaly with some doubt: a page that only looks
  /// different than the step described is not an error.
  static let strictAnomalyQuestion =
    "An error message, an alert, a permission prompt or a dialog that blocks the step is visible. A page that merely looks different than described, lacks an expected heading, or is still loading is not such a problem."

  public static func postCheck(step: Step, observation: AppObservation, outline: [String], changing: Bool = false, resolved: ResolvedTarget = .none, strictAnomaly: Bool = false) -> DecisionRequest {
    var lines = header(observation, step: step)
    if let i = lines.firstIndex(where: { $0.hasPrefix("Planned action:") }) {
      lines[i] = "Action just performed: \(actionSummary(step.action))"
    }
    if !outline.isEmpty {
      lines.append("Visible elements now:")
      lines += outline
    }
    if case .box(let bounds) = resolved, let frame = observation.screenshot?.frame,
       frame.width > 0, frame.height > 0 {
      lines.append("The target occupied left \(fmt((bounds.x - frame.x) / frame.width)), top \(fmt((bounds.y - frame.y) / frame.height)), width \(fmt(bounds.width / frame.width)), height \(fmt(bounds.height / frame.height)) of the screenshot before the action.")
    }
    if changing { lines.append("The window title or accessibility outline changed since the preceding check.") }
    if let shot = observation.screenshot { lines.append("Screenshot of the window now: \(shot.image.ref)") }
    return DecisionRequest(
      state: lines.joined(separator: "\n"),
      images: observation.screenshot.map { [$0.image] } ?? [],
      questions: [
        Question(id: QuestionID.postcondition, instructions: step.postcondition, kind: .yesNo()),
        // The same judgment in plain words: Jev rates a vague or compound postcondition low even
        // when the step plainly worked, but answers this one well.
        Question(
          id: QuestionID.intent,
          instructions: "The step \"\(step.intent)\" has worked: the screen shows its result.",
          kind: .yesNo()),
        Question(
          id: QuestionID.anomaly,
          instructions: strictAnomaly ? Self.strictAnomalyQuestion : Self.anomalyQuestion,
          kind: .yesNo()),
        Question(
          id: QuestionID.next, instructions: "What should happen next for the current step? Choose wait while the interface is still loading or transitioning; an empty or blank content area right after navigating means it is still loading.",
          kind: .choice(nextOptions)),
      ])
  }

  static func focusCheck(step: Step, successor: Step, observation: AppObservation,
                         field: SpeculativeFieldWrite.Field, visualBox: Bool) -> DecisionRequest {
    var lines = header(observation, step: step)
    lines += ["The click has just happened. Verify its result: \(step.postcondition)",
      "Intended field for the next step: \(FocusedField(element: field.element).summary)",
      "AX focus on that field: \(field.element.focused.map(String.init) ?? "unknown")",
      "Next step: \(successor.intent)"]
    var questions = [Question(id: QuestionID.focus,
      instructions: "Did the click successfully focus the intended editable field and achieve the stated click result?",
      kind: .yesNo())]
    if let shot = observation.screenshot {
      lines.append("Window after the click: \(shot.image.ref)")
      if visualBox {
        questions.append(Question(id: QuestionID.focusBox,
          instructions: "Locate the bounds of the text field that visibly has input focus (caret or focus ring).",
          kind: .box(imageRef: shot.image.ref)))
      }
    }
    return DecisionRequest(state: lines.joined(separator: "\n"),
      images: observation.screenshot.map { [$0.image] } ?? [], questions: questions)
  }

  /// Readable summary of System 1 answers, for System 2 and the log.
  public static func summarize(_ result: DecisionResult) -> [String] {
    result.answers.keys.sorted().map { id in
      switch result.answers[id]! {
      case .choice(let c, let conf, let p):
        let top = p.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key)=\(fmt($0.value))" }
        return "\(id): \(c) (confidence \(fmt(conf)); \(top.joined(separator: ", ")))"
      case .score(let s, let conf, _): return "\(id): score \(fmt(s)) (confidence \(fmt(conf)))"
      case .yesNo(let p): return "\(id): \(fmt(p))"
      case .box(let b, let conf):
        return "\(id): box t=\(fmt(b.top)) b=\(fmt(b.bottom)) l=\(fmt(b.left)) r=\(fmt(b.right)) conf=\(conf.map(fmt) ?? "-")"
      }
    }
  }

  static func fmt(_ d: Double) -> String { String(format: "%.2f", d) }
}

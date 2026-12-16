import AIComputerDriverKit

/// A focus-independent AX write with a known inverse, tied to the same field and window.
struct SpeculativeFieldWrite {
  enum Outcome { case committed, sequential, unknown }
  enum Check { case focus, postcondition }

  struct Field {
    let element: DriverElement
    let snapshotId: String

    var target: ResolvedTarget { .element(snapshotId: snapshotId, element: element) }
    var value: String? { element.value }
  }

  let successor: Step
  let original: String
  let action: Action
  let check: Check
  private let element: DriverElement

  init?(step: Step, successor: Step, target: ResolvedTarget, before: AppObservation) {
    guard step.risk != .irreversible, successor.risk != .irreversible,
          let spec = successor.target, successor.effectivePrecondition == nil,
          case .element(_, let first) = target, Self.isWritableField(first),
          !RiskyRequest.matches(successor.intent)
    else { return nil }

    let element: DriverElement
    let check: Check
    switch (step.action.kind, successor.action.kind) {
    case (.press, .type), (.press, .setValue):
      guard step.target == spec else { return nil }
      element = first
      check = .focus
    case (.setValue, .setValue):
      guard step.target != spec,
            let match = Self.uniqueField(for: spec, in: before.snapshot), match.index != first.index
      else { return nil }
      element = match
      check = .postcondition
    default: return nil
    }
    guard let original = element.value,
          successor.action.kind != .type || original.isEmpty,
          let value = successor.action.kind == .type ? successor.action.text : successor.action.value,
          value != original, !value.contains(where: { $0.isNewline || $0 == "⏎" })
    else { return nil }
    self.successor = successor
    self.element = element
    self.original = original
    self.check = check
    self.action = Action(kind: .setValue, value: value)
  }

  private static func uniqueField(for target: TargetSpec, in snapshot: DriverSnapshotResult?) -> DriverElement? {
    guard let snapshot, let role = target.roleHint else { return nil }
    let names = Set((target.textHints ?? []) + [target.description])
    let matches = snapshot.elements.filter { element in
      Self.isWritableField(element) && element.role == role
        && (element.label.map(names.contains) == true || element.identifier.map(names.contains) == true)
    }
    return matches.count == 1 ? matches.first : nil
  }

  static func isWritableField(_ field: DriverElement) -> Bool {
    ["AXTextField", "AXTextArea", "AXSearchField"].contains(field.role)
      && field.subrole != "AXSecureTextField" && field.enabled != false && !field.valueTruncated
      && field.settableAttributes.contains(where: { $0 == "AXValue" || $0 == "Value" })
      && (field.identifier?.isEmpty == false || (field.label?.isEmpty == false && field.frame != nil))
  }

  /// The same field in a later snapshot: by identifier, else by role, label and frame.
  static func sameField(as element: DriverElement, in snapshot: DriverSnapshotResult?) -> DriverElement? {
    guard let snapshot else { return nil }
    let matches = snapshot.elements.filter { candidate in
      guard candidate.role == element.role else { return false }
      if let id = element.identifier, !id.isEmpty { return candidate.identifier == id }
      return candidate.label == element.label && candidate.frame == element.frame
    }
    return matches.count == 1 ? matches.first : nil
  }

  func field(in view: AppObservation, window: Int) -> Field? {
    guard !view.blocked, view.windowId == window, let snapshot = view.snapshot,
          snapshot.target.windowId == window, snapshot.target.pid == view.app.pid else { return nil }
    let matches = snapshot.elements.filter { candidate in
      guard Self.isWritableField(candidate), candidate.role == element.role else { return false }
      if let id = element.identifier, !id.isEmpty { return candidate.identifier == id }
      return candidate.label == element.label && candidate.frame == element.frame
    }
    guard matches.count == 1, let match = matches.first else { return nil }
    return Field(element: match, snapshotId: snapshot.snapshotId)
  }

  func confirmsFocus(_ result: DecisionResult, view: AppObservation, field: Field, policy: EscalationPolicy) -> Bool {
    guard let focus = result[StateComposer.QuestionID.focus]?.yesProbability,
          focus >= policy.thresholds.postcondition, field.element.focused != false,
          view.focusedElement.map({ $0.index == field.element.index }) ?? true else { return false }
    if let box = policy.acceptBox(result[StateComposer.QuestionID.focusBox]), let shot = view.screenshot,
       let frame = field.element.frame {
      return frame.contains(shot.point(for: box))
    }
    return field.element.focused == true
  }
}

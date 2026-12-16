import AIComputerDriverKit

/// A focus-independent AX write with a known inverse, tied to the same field and window.
struct SpeculativeFieldWrite {
  enum Outcome { case committed, sequential, unknown }

  struct Field {
    let element: DriverElement
    let snapshotId: String

    var target: ResolvedTarget { .element(snapshotId: snapshotId, element: element) }
    var value: String? { element.value }
  }

  let successor: Step
  let original: String
  let action: Action
  private let element: DriverElement

  init?(step: Step, successor: Step, target: ResolvedTarget) {
    guard step.action.kind == .press, step.risk != .irreversible, successor.risk != .irreversible,
          let spec = step.target, successor.target == spec, successor.effectivePrecondition == nil,
          case .element(_, let element) = target, Self.isWritableField(element),
          let original = element.value,
          let value = switch successor.action.kind {
          case .setValue: successor.action.value
          case .type where original.isEmpty: successor.action.text
          default: nil as String?
          },
          value != original, !value.contains(where: { $0.isNewline || $0 == "⏎" }),
          !RiskyRequest.matches(successor.intent)
    else { return nil }
    self.successor = successor
    self.element = element
    self.original = original
    self.action = Action(kind: .setValue, value: value)
  }

  private static func isWritableField(_ field: DriverElement) -> Bool {
    ["AXTextField", "AXTextArea", "AXSearchField"].contains(field.role)
      && field.subrole != "AXSecureTextField" && field.enabled != false && !field.valueTruncated
      && field.settableAttributes.contains(where: { $0 == "AXValue" || $0 == "Value" })
      && (field.identifier?.isEmpty == false || (field.label?.isEmpty == false && field.frame != nil))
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

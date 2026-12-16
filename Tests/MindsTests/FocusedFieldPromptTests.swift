import Foundation
import ReflexCore
import Testing

@testable import Minds

/// System 2 prompts: the focused field is a structured block apart from the page context, and
/// planning and repair carry the atomic-step rules.
@Suite struct FocusedFieldPromptTests {
  static func context(focused: FocusedField?, windowTitle: String? = "Chill Mix – Startseite") -> ReasoningContext {
    ReasoningContext(
      frontmostApp: "Browser", windowTitle: windowTitle, runningApps: ["Browser"],
      visibleElements: ["e1: Suchen"], locale: "de_DE", now: Date(timeIntervalSince1970: 0),
      focusedField: focused)
  }

  static func repairRequest(_ context: ReasoningContext) -> RepairRequest {
    let step = Step(
      id: "s2", intent: "Suche und abspielen", action: Action(kind: .delegate, text: "chill mix"),
      target: TargetSpec(description: "search field"), postcondition: "Die Suche zeigt Ergebnisse",
      risk: .none)
    return RepairRequest(
      userRequest: "Spiele chill mix", plan: Plan(goal: "Musik", steps: [step]), currentStepId: "s2",
      reason: .postconditionFailed, completedStepIds: ["s1"], context: context, decisionSummary: [])
  }

  @Test func emptyFocusedFieldIsStatedAndWindowTitleIsLabelledAsPageContext() {
    let prompt = ClaudePlanSchema.planPrompt(
      request: "Spiele chill mix",
      context: Self.context(focused: FocusedField(role: "AXTextField", label: "\"Suchen\"", content: .empty)))
    #expect(prompt.contains("Window title (page context, not the focused field's text): \"Chill Mix – Startseite\""))
    #expect(prompt.contains("- Text: empty (the field holds no text)"))
    #expect(!prompt.contains("Focused element:"))
    #expect(!prompt.contains("Window: "))
  }

  @Test func missingFocusReadIsNotAnEmptyFieldInThePrompt() {
    let prompt = ClaudePlanSchema.planPrompt(request: "r", context: Self.context(focused: nil))
    #expect(prompt.contains("Focused field: not known (no focus was read; this is not an empty field)."))
  }

  @Test func privateFieldContentNeverReachesThePrompt() {
    let focused = FocusedField(role: "AXTextField", label: nil, content: .withheld)
    let prompt = ClaudePlanSchema.planPrompt(request: "r", context: Self.context(focused: focused))
    #expect(!prompt.contains("hunter2"))
    #expect(prompt.contains("private (secure or private field; its content is not shared)"))
  }

  @Test func planningRulesRequireAtomicStepsAndFieldCheck() {
    let rules = ClaudePlanSchema.rules
    #expect(rules.contains("Atomic steps: each step has one target, one action and one postcondition"))
    #expect(rules.contains("A later step never depends on a result an earlier step has not yet shown"))
    #expect(rules.contains("Read the \"Focused field\" block before typing"))
    #expect(rules.contains("A window or page title never tells what"))
    #expect(rules.contains("A delegate step never carries a search together with what follows it"))
    // Legitimate single actions stay single steps.
    #expect(rules.contains("a key chord, a menu path, a press, or text ending in"))
  }

  @Test func repairPromptRepairsAtomicallyAndDoesNotTrustEmptyLookingFields() {
    let repair = ClaudePlanSchema.repairPrompt(Self.repairRequest(Self.context(focused: nil)))
    #expect(repair.contains("Repair atomically: each new step has one target, one action and one postcondition"))
    #expect(repair.contains("a search, its result check and the choice of a result are separate steps"))
    #expect(repair.contains("an empty or unknown field is not a filled one"))
  }

  @Test func repairPromptCarriesFocusedFieldApartFromPlanState() {
    let focused = FocusedField(role: "AXTextField", label: nil, content: .unknown)
    let repair = ClaudePlanSchema.repairPrompt(Self.repairRequest(Self.context(focused: focused)))
    #expect(repair.contains("- Text: unknown (the app does not expose the field's text; this is not empty)"))
    #expect(repair.contains("Window title (page context, not the focused field's text)"))
  }

  @Test func atomicGuidanceIsInTheStepSchemaDescriptions() throws {
    let intent = ClaudePlanSchema.step["properties"]?["intent"]?["description"]?.stringValue ?? ""
    let postcondition = ClaudePlanSchema.step["properties"]?["postcondition"]?["description"]?.stringValue ?? ""
    #expect(intent.contains("One objective only"))
    #expect(postcondition.contains("one checkable fact"))
  }
}

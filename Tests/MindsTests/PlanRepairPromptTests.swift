import Foundation
import ReflexCore
import Testing

@testable import Minds

/// The plan and repair prompts carry the navigation rule, the spatial-target rule and the failed
/// tries of the current step; these are the wordings the regression tests guard.
@Suite struct PlanRepairPromptTests {
  private func repair(attempts: [String]) -> String {
    let plan = Plan(goal: "Artikel öffnen", steps: [
      Step(id: "s2", intent: "Artikel öffnen", action: .press, target: TargetSpec(description: "Artikel"),
        postcondition: "Ein Artikel ist offen", risk: .irreversible),
    ])
    let request = RepairRequest(userRequest: "öffne orf news und dort den ersten artikel", plan: plan,
      currentStepId: "s2", reason: .lowConfidence, completedStepIds: ["s1"], context: ReasoningContext(),
      decisionSummary: ["box: conf=0.22"], attempts: attempts)
    return ClaudePlanSchema.repairPrompt(request)
  }

  @Test func failedTriesAreListedWithTheirEvidence() {
    let prompt = repair(attempts: ["s2: press on Artikel failed (lowConfidence), box conf 0.22"])
    #expect(prompt.contains("Failed tries on this step"))
    #expect(prompt.contains("- s2: press on Artikel failed (lowConfidence), box conf 0.22"))
    #expect(prompt.contains("Never replace a press or typing with scrolling on the same target"))
  }

  @Test func noFailedTriesNoSection() {
    #expect(!repair(attempts: []).contains("Failed tries on this step"))
  }

  @Test func rulesStateNavigationIsNotIrreversible() {
    #expect(ClaudePlanSchema.rules.contains("following a link only to read its page, is risk none"))
    #expect(ClaudePlanSchema.rules.contains("When unsure, mark irreversible."))
    #expect(ClaudePlanSchema.rules.contains("der erste Artikel"))
  }
}

import Foundation

/// A launch receipt proves only that the app opened. A plan's free-form goal
/// cannot stand in for the actions that should follow it.
enum PlanCoverage {
  static func missingObjective(in plan: Plan, request: String) -> String? {
    guard !plan.steps.isEmpty, plan.steps.allSatisfy({ [.openApp, .wait].contains($0.action.kind) }),
          let launch = plan.steps.first(where: { $0.action.kind == .openApp }),
          let split = request.range(of: #"(?i)\s+(?:und dann|und|and then|and|then|dann)\s+|[,;]\s*"#, options: .regularExpression),
          let app = HandRouting.firstAppName(in: String(request[..<split.lowerBound])),
          launch.action.appName == nil || launch.action.appName?.caseInsensitiveCompare(app) == .orderedSame
    else { return nil }
    let rest = request[split.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rest.isEmpty else { return nil }
    // Opening two explicitly requested apps is a complete plan.
    if let second = HandRouting.firstAppName(in: rest), HandRouting.firstClause(rest) == rest,
       plan.steps.contains(where: { $0.action.kind == .openApp && $0.action.appName?.caseInsensitiveCompare(second) == .orderedSame }) {
      return nil
    }
    return rest
  }
}

import ReflexCore

// Task pipeline. Filled in by steps 4.4 (orchestrator) and 5.1 (System 2).
extension AppController {
  func startTask(_ request: String) {
    presenter.show(AgentStatus(phase: .failed, activity: "Noch nicht verdrahtet", target: request))
  }

  func runNotesDemo() {}

  func shutdownPipeline() {}
}

import ReflexApp

/// The App target stays thin: all behavior lives in the Reflex package (`ReflexApp`).
@main
enum ReflexMain {
  @MainActor
  static func main() {
    ReflexApplication.run()
  }
}

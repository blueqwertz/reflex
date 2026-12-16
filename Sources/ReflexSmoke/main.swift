import Foundation
import Minds
import ReflexCore

// reflex-smoke: one live call per provider, to check key, endpoint and wire format.
//
//   reflex-smoke jev    [--settings FILE] [--image FILE] [--record DIR]
//   reflex-smoke claude [--settings FILE] [--image FILE] [--record DIR] [--difficult]
//
// Keys come from the Keychain (macOS, stored by the onboarding) or the environment
// (TYPESAFE_API_KEY, ANTHROPIC_API_KEY). Keys are never printed. `--record` writes the exchange
// (headers redacted, base64 shortened) for re-checking the test fixtures.

let usage = """
  usage: reflex-smoke answer QUESTION
         reflex-smoke jev|claude [--settings FILE] [--image FILE] [--record DIR] [--difficult]
         reflex-smoke planbench [--settings FILE] [--image FILE] [--variants a,b] [--reps N] [--only ids] [--out FILE] [--show]
  """

func secrets() -> any SecretStore {
  #if canImport(Security)
  ChainedSecretStore([KeychainSecretStore(), EnvironmentSecretStore()])
  #else
  EnvironmentSecretStore()
  #endif
}

func loadImage(_ path: String?) throws -> ImageAsset? {
  guard let path else { return nil }
  let data = try Data(contentsOf: URL(fileURLWithPath: path))
  guard let dims = ImageDimensions.of(data) else { throw CLIError("\(path) is not a PNG or JPEG") }
  return ImageAsset(ref: "screen", data: data, format: dims.format, pixelWidth: dims.width, pixelHeight: dims.height)
}

func ms(_ d: Duration) -> Int { Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000) }

func smokeJev(_ settings: ReflexSettings, image: ImageAsset?, transport: any HTTPTransport) async throws {
  let model = try JevDecisionModel(settings: settings.decision, apiKey: secrets().secret(.typesafe), transport: transport)
  var state = """
    Die App Notizen ist vorne. In der Symbolleiste gibt es die Knöpfe e1 (AXButton 'Neue Notiz') \
    und e2 (AXButton 'Löschen'). Aufgabe: eine neue Notiz anlegen.
    """
  var questions = [
    Question(id: "open", instructions: "Ist die App Notizen vorne?", kind: .yesNo()),
    Question(
      id: "grounding", instructions: "Welches Element legt eine neue Notiz an?",
      kind: .choice([ChoiceOption("e1", "Knopf Neue Notiz"), ChoiceOption("e2", "Knopf Löschen"), ChoiceOption("none", "keines")])),
    Question(id: "risk", instructions: "Wie riskant ist ein Klick auf e1?", kind: .score(["harmlos", "gering", "mittel", "hoch", "unumkehrbar"])),
  ]
  if image != nil {
    state += " Ein Bildschirmfoto des Fensters liegt als screen bei."
    questions.append(Question(id: "box", instructions: "Wo ist der Knopf zum Anlegen einer neuen Notiz? (Bild: screen)", kind: .box(imageRef: "screen")))
  }
  let result = try await model.decide(DecisionRequest(state: state, images: image.map { [$0] } ?? [], questions: questions))
  print("jev ok: \(result.answeredBy), \(ms(result.latency)) ms, tokens \(result.usage.map { "\($0.inputTokens)/\($0.outputTokens)" } ?? "-")")
  for q in questions { print("  \(q.id): \(result[q.id].map(DecisionReplay.describe) ?? "–")") }
}

func smokeClaude(_ settings: ReflexSettings, image: ImageAsset?, difficult: Bool, transport: any HTTPTransport) async throws {
  let config = difficult ? (settings.reasoningDifficult ?? settings.reasoning) : settings.reasoning
  let model = try ClaudeReasoningModel(settings: config, apiKey: secrets().secret(.anthropic), transport: transport)
  let context = ReasoningContext(
    frontmostApp: "Finder", windowTitle: "Schreibtisch", runningApps: ["Finder", "Notizen"],
    visibleElements: ["AXMenuBarItem 'Ablage' · Menüleiste"], screenshot: image, locale: settings.language == "de" ? "de_DE" : "en_US")
  let start = ContinuousClock.now
  let plan = try await model.plan(request: "Lege in Notizen eine neue Notiz mit dem Text „Reflex-Test“ an.", context: context)
  print("claude ok: \(config.modelId), \(ms(ContinuousClock.now - start)) ms, \(plan.steps.count) steps")
  print("  goal: \(plan.goal)")
  for step in plan.steps {
    print("  \(step.id) [\(step.risk.rawValue)] \(step.action.kind.rawValue): \(step.intent)\(step.target.map { " → \($0.description)" } ?? "")")
  }
}

/// Streams a direct answer with the answer model (planner model; key from OPENROUTER_API_KEY etc.).
func smokeAnswer(_ settings: ReflexSettings, question: String) async throws {
  guard let model = settings.answerModel else { throw ProviderError.misconfigured("no answer model") }
  let key = ProcessInfo.processInfo.environment[ProviderCatalog.info(model.provider)?.secretKey.rawValue ?? ""]
  let wire: StreamingAnswerer.Wire = ProviderCatalog.info(model.provider)?.api == .anthropicMessages ? .anthropic : .chatCompletions
  let answerer = try StreamingAnswerer(settings: model, apiKey: key, wire: wire)
  let start = ContinuousClock.now
  var first: Duration?
  for try await piece in answerer.stream(question, context: AnswerContext()) {
    if first == nil { first = ContinuousClock.now - start }
    try FileHandle.standardOutput.write(contentsOf: Data(piece.utf8))
  }
  print("\n\n[first piece after \(first.map { "\($0)" } ?? "-"), total \(ContinuousClock.now - start)]")
}

/// `reflex-smoke terminal --dir DIR GOAL`: the terminal agent with the planner model, in DIR.
/// Reading commands run; changing ones run only when they stay inside DIR (no ~, .., /Users);
/// refused ones go back to the model, as in the app.
func smokeTerminal(_ settings: ReflexSettings, goal: String, directory: String) async throws {
  guard let model = settings.planner ?? Optional(settings.reasoning) else { throw ProviderError.misconfigured("no model") }
  let key = ProcessInfo.processInfo.environment[ProviderCatalog.info(model.provider)?.secretKey.rawValue ?? ""]
  let reasoning: any ReasoningModel =
    ProviderCatalog.info(model.provider)?.api == .anthropicMessages
    ? try ClaudeReasoningModel(settings: model, apiKey: key)
    : try ChatCompletionsReasoningModel(settings: model, apiKey: key)
  var history: [TerminalTurn] = []
  for turn in 0..<12 {
    let start = ContinuousClock.now
    let move = try await reasoning.nextTerminalMove(
      TerminalRequest(goal: goal, userRequest: goal, directory: directory, history: history, turnsLeft: 12 - turn))
    print("[\(ContinuousClock.now - start)] \(move.purpose)")
    if move.isDone {
      print("DONE: \(move.summary ?? "")")
      return
    }
    let command = move.command ?? ""
    let safety = CommandClassifier.classify(command)
    print("  $ \(command)\n  safety: \(safety.map { "\($0)" } ?? "System 1")")
    let inner = command.replacingOccurrences(of: directory, with: "")
    let outside = inner.contains("~") || inner.contains("..") || inner.contains("/Users")
    if case .refuse(let why) = safety {
      history.append(TerminalTurn(purpose: move.purpose, command: command, outcome: .refused("forbidden: \(why)")))
      continue
    }
    if safety != .auto, outside {
      print("  (smoke: not run, leaves the folder)")
      history.append(TerminalTurn(purpose: move.purpose, command: command, outcome: .refused("user declined")))
      continue
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = ["-c", command]
    process.currentDirectoryURL = URL(fileURLWithPath: directory)
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    print(output.split(separator: "\n").prefix(8).map { "    | \($0)" }.joined(separator: "\n"))
    history.append(
      TerminalTurn(purpose: move.purpose, command: command, outcome: .ran(ShellResult(exitCode: process.terminationStatus, output: output))))
  }
  print("too many commands")
}

func main() async -> Int32 {
  let args: CLIArguments
  do {
    args = try CLIArguments(Array(CommandLine.arguments.dropFirst()), valued: ["settings", "image", "record", "variants", "reps", "only", "out", "dir"])
  } catch {
    print("\(error)\n\(usage)")
    return 2
  }
  guard let which = args.positionals.first, ["jev", "claude", "planbench", "answer", "terminal"].contains(which) else {
    print(usage)
    return 2
  }
  let settings = SettingsStore(url: args["settings"].map { URL(fileURLWithPath: $0) } ?? SettingsStore.defaultURL).load()
  var transport: any HTTPTransport = URLSessionTransport()
  if let dir = args["record"] { transport = RecordingTransport(transport, directory: URL(fileURLWithPath: dir)) }
  do {
    let image = try loadImage(args["image"])
    switch which {
    case "jev": try await smokeJev(settings, image: image, transport: transport)
    case "planbench": try await PlanBench.run(settings, args: args, image: image)
    case "answer": try await smokeAnswer(settings, question: args.positionals.dropFirst().joined(separator: " "))
    case "terminal":
      try await smokeTerminal(
        settings, goal: args.positionals.dropFirst().joined(separator: " "),
        directory: args["dir"] ?? FileManager.default.currentDirectoryPath)
    default: try await smokeClaude(settings, image: image, difficult: args.has("difficult"), transport: transport)
    }
    return 0
  } catch {
    print("\(which) failed: \(error)")
    return 1
  }
}

exit(await main())

import Foundation
import Minds
import ReflexCore

// reflex-replay: re-asks the System 1 questions of a decision log to another decision model and
// compares the answers (EXECUTION-PLAN 6.2).
//
//   reflex-replay <decisions-YYYY-MM-DD.jsonl> [--model typesafe:jev-1.14.0] [--endpoint URL]
//                 [--settings settings.json] [--images DIR] [--limit N] [--task ID]
//
// Images come from `<log dir>/images` (saved when "logImages" is on). The key comes from the
// Keychain (macOS) or the environment (TYPESAFE_API_KEY).

let usage = """
  usage: reflex-replay <log.jsonl> [--model provider:modelId] [--endpoint URL] [--settings FILE]
                       [--images DIR] [--limit N] [--task ID]
  """

func secrets() -> any SecretStore {
  #if canImport(Security)
  ChainedSecretStore([KeychainSecretStore(), EnvironmentSecretStore()])
  #else
  EnvironmentSecretStore()
  #endif
}

func main() async -> Int32 {
  let args: CLIArguments
  do {
    args = try CLIArguments(Array(CommandLine.arguments.dropFirst()), valued: ["model", "endpoint", "settings", "images", "limit", "task"])
  } catch {
    print("\(error)\n\(usage)")
    return 2
  }
  guard let path = args.positionals.first, !args.has("help") else {
    print(usage)
    return 2
  }
  let logURL = URL(fileURLWithPath: path)
  let settings = SettingsStore(url: args["settings"].map { URL(fileURLWithPath: $0) } ?? SettingsStore.defaultURL).load()
  var model = settings.decision
  if let raw = args["model"] {
    guard let choice = ModelChoice(raw) else {
      print("--model must look like provider:modelId")
      return 2
    }
    model = model.switching(to: choice, template: ReflexSettings.defaultDecision)
  }
  if let endpoint = args["endpoint"] { model.endpoint = endpoint }

  let decision: any DecisionModel
  do {
    guard model.provider == "typesafe" else { throw ProviderError.misconfigured("no adapter for provider \(model.provider)") }
    decision = try JevDecisionModel(settings: model, apiKey: secrets().secret(.typesafe))
  } catch {
    print("cannot build the decision model: \(error)")
    return 1
  }

  var entries = DecisionLog.readLenient(logURL)
  if let task = args["task"] { entries = entries.filter { $0.taskId == task } }
  let imageDir = args["images"].map { URL(fileURLWithPath: $0) } ?? logURL.deletingLastPathComponent()
  var (cases, skipped) = DecisionReplay.cases(from: entries, image: DecisionReplay.imageLoader(directory: imageDir))
  if let limit = args["limit"].flatMap(Int.init) { cases = Array(cases.prefix(limit)) }
  guard !cases.isEmpty else {
    print("no replayable decisions in \(logURL.lastPathComponent) (\(skipped.count) skipped)")
    skipped.prefix(10).forEach { print("  \($0)") }
    return 1
  }
  if args.has("show") {
    // Per case: every answer of the replayed model, for questions the log never asked too.
    for c in cases {
      let step = c.request.state.split(separator: "\n").first { $0.hasPrefix("Current step:") } ?? ""
      do {
        let result = try await decision.decide(c.request)
        let answers = c.request.questions.map { q -> String in
          switch result.answers[q.id] {
          case .yesNo(let p)?: return "\(q.id)=\(String(format: "%.2f", p))"
          case .choice(let choice, _, let probs)?: return "\(q.id)=\(choice) \(String(format: "%.2f", probs[choice] ?? 0))"
          default: return "\(q.id)=-"
          }
        }
        print("\(c.taskId)/\(c.stepId ?? "-") \(step.dropFirst(14)) | \(answers.joined(separator: " "))")
      } catch {
        print("\(c.taskId)/\(c.stepId ?? "-") failed: \(error)")
      }
    }
    return 0
  }
  print("\(cases.count) decisions, recorded with \(Set(cases.map(\.recordedModel)).sorted().joined(separator: ", "))")
  var report = await DecisionReplay.run(cases, against: decision) { i, n in
    FileHandle.standardError.write(Data("\r\(i)/\(n)".utf8))
  }
  FileHandle.standardError.write(Data("\n".utf8))
  report.skipped = skipped
  print(DecisionReplay.format(report, model: ModelChoice(model).description))
  return report.failed.isEmpty ? 0 : 1
}

exit(await main())

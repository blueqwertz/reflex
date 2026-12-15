import Foundation
import Minds
import ReflexCore

// reflex-smoke planbench: times plan() for several model settings on fixed requests (Phase 7).
//
//   reflex-smoke planbench [--variants a,b] [--reps N] [--image FILE] [--out FILE] [--show]
//
// Variants run interleaved (round-robin, order rotated each round) so service drift hits all of
// them alike. Per variant: median/p90 latency, plans returned, plans passing the fixture check,
// mean tokens (input, cache read, output) and cost. --show prints every variant's first plan per
// request side by side for a quality read. Every run is billed.

struct BenchFixture {
  var id: String
  var request: String
  var context: ReasoningContext
  /// A coarse check that the plan does what was asked; nil = passes.
  var check: @Sendable (Plan) -> String?
}

struct BenchVariant {
  var name: String
  var settings: ModelSettings
  var screenshot: Bool
}

enum PlanBench {
  static let endpoint = "https://api.anthropic.com/v1/messages"

  static func variants(base: ReflexSettings) -> [String: BenchVariant] {
    func claude(_ model: String, _ params: [String: String]) -> ModelSettings {
      var p = ["maxTokens": "8192", "timeoutSeconds": "90", "anthropicVersion": "2026-10-21"]
      p.merge(params) { _, new in new }
      return ModelSettings(provider: "anthropic", modelId: model, endpoint: endpoint, parameters: p)
    }
    func cerebras(_ model: String, _ params: [String: String]) -> ModelSettings {
      var p = ["maxTokens": "4096", "timeoutSeconds": "20"]
      p.merge(params) { _, new in new }
      return ModelSettings(provider: "cerebras", modelId: model, endpoint: "https://api.cerebras.ai/v1/chat/completions", parameters: p)
    }
    func openrouter(_ params: [String: String], model: String? = nil) -> ModelSettings {
      var m = ReflexSettings.defaultPlanner
      if let model { m.modelId = model }
      m.parameters.merge(params) { _, new in new }
      return m
    }
    let fallback = ["betas": "server-side-fallback-2026-07-01", "fallbacks": "default"]
    var list: [BenchVariant] = [
      BenchVariant(name: "current", settings: base.reasoning, screenshot: true),
      BenchVariant(name: "sonnet-medium", settings: claude("claude-sonnet-5-5", fallback.merging(["effort": "medium"]) { $1 }), screenshot: true),
      BenchVariant(name: "sonnet-low", settings: claude("claude-sonnet-5-5", fallback.merging(["effort": "low"]) { $1 }), screenshot: true),
      BenchVariant(name: "sonnet-low-noimg", settings: claude("claude-sonnet-5-5", fallback.merging(["effort": "low"]) { $1 }), screenshot: false),
      BenchVariant(name: "haiku-low", settings: claude("claude-haiku-5-5", ["effort": "low"]), screenshot: true),
      BenchVariant(name: "haiku-low-noimg", settings: claude("claude-haiku-5-5", ["effort": "low"]), screenshot: false),
      BenchVariant(name: "haiku-nothink", settings: claude("claude-haiku-5-5", ["effort": "low", "thinking": "disabled"]), screenshot: true),
      BenchVariant(name: "haiku-nothink-noimg", settings: claude("claude-haiku-5-5", ["effort": "low", "thinking": "disabled"]), screenshot: false),
      BenchVariant(name: "haiku-medium", settings: claude("claude-haiku-5-5", ["effort": "medium"]), screenshot: true),
      BenchVariant(name: "qwen-none", settings: cerebras("qwen-3.8-27b", ["reasoningEffort": "none"]), screenshot: true),
      BenchVariant(name: "qwen-none-noimg", settings: cerebras("qwen-3.8-27b", ["reasoningEffort": "none"]), screenshot: false),
      BenchVariant(name: "qwen-low", settings: cerebras("qwen-3.8-27b", ["reasoningEffort": "low"]), screenshot: true),
      BenchVariant(name: "or-qwen", settings: openrouter(["providerOrder": "cerebras", "requireParameters": ""], model: "qwen/qwen3.8-27b"), screenshot: true),
      BenchVariant(name: "or-qwen-noimg", settings: openrouter(["providerOrder": "cerebras", "requireParameters": ""], model: "qwen/qwen3.8-27b"), screenshot: false),
      BenchVariant(name: "or-qwen-fastest", settings: openrouter(["providerOrder": "", "providerSort": "throughput"], model: "qwen/qwen3.8-27b"), screenshot: false),
      BenchVariant(name: "or-qwen-cerebras", settings: openrouter(["responseFormat": "none", "providerOrder": "cerebras", "requireParameters": ""], model: "qwen/qwen3.8-27b"), screenshot: true),
      BenchVariant(name: "or-qwen-cerebras-noimg", settings: openrouter(["responseFormat": "none", "providerOrder": "cerebras", "requireParameters": ""], model: "qwen/qwen3.8-27b"), screenshot: false),
      BenchVariant(name: "ds-ultrafast", settings: openrouter(["providerOrder": "fireworks/ultrafast,particle-ai/us/fast,modal/fast", "requireParameters": "true"], model: "deepseek/deepseek-v4.1-flash-1214"), screenshot: true),
      BenchVariant(name: "ds-ultrafast-noimg", settings: openrouter(["providerOrder": "fireworks/ultrafast,particle-ai/us/fast,modal/fast", "requireParameters": "true"], model: "deepseek/deepseek-v4.1-flash-1214"), screenshot: false),
      BenchVariant(name: "ds-sort", settings: openrouter(["providerOrder": "", "requireParameters": "true"], model: "deepseek/deepseek-v4.1-flash-1214"), screenshot: true),
      BenchVariant(name: "nemotron-vl", settings: openrouter(["providerOrder": "", "requireParameters": "true"], model: "nvidia/nemotron-3.5-super-vl"), screenshot: true),
      BenchVariant(name: "glm-flash", settings: openrouter(["providerOrder": "", "requireParameters": "true"], model: "z-ai/glm-5.3-flash"), screenshot: true),
      BenchVariant(name: "gptoss-low-noimg", settings: cerebras("gpt-oss-120b", ["reasoningEffort": "low", "images": "off"]), screenshot: false),
    ]
    if let planner = base.planner {
      list.append(BenchVariant(name: "planner", settings: planner, screenshot: base.planScreenshot))
    }
    return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
  }

  /// $ per million tokens: input, output. Cache reads 0.1x input, 5-minute writes 1.25x.
  static let prices: [String: (Double, Double)] = [
    "claude-haiku-5-5": (0.10, 0.50), "qwen-3.8-27b": (0.99, 1.49), "qwen/qwen3.8-27b": (0.99, 1.49), "deepseek/deepseek-v4.1-flash-1214": (0.375, 1.5),
    "nvidia/nemotron-3.5-super-vl": (0.2, 0.9), "z-ai/glm-5.3-flash": (0.3, 1.3), "gpt-oss-120b": (0.35, 0.75), "claude-sonnet-5-5": (2.0, 10.0), "claude-opus-5-5": (4.0, 20.0),
  ]

  struct Call {
    var variant: String
    var fixture: String
    var ms: Int
    var usage: ClaudeReasoningModel.Usage
    var plan: Plan?
    var error: String?
    var checkProblem: String?
  }

  static func run(_ base: ReflexSettings, args: CLIArguments, image: ImageAsset?) async throws {
    let all = variants(base: base)
    let names = (args["variants"] ?? "current,haiku-low,haiku-low-noimg,haiku-nothink-noimg")
      .split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
    let chosen = try names.map { name in
      guard let v = all[name] else { throw CLIError("unknown variant \(name); known: \(all.keys.sorted().joined(separator: ", "))") }
      return v
    }
    let reps = Int(args["reps"] ?? "2") ?? 2
    let fixtures = Self.fixtures(image: image, filter: args["only"])
    let store = secrets()
    let meter = UsageMeter()
    var calls: [Call] = []
    print("planbench: \(fixtures.count) requests × \(chosen.count) variants × \(reps) reps = \(fixtures.count * chosen.count * reps) calls")
    for rep in 0..<reps {
      for (fi, fixture) in fixtures.enumerated() {
        let shift = (rep + fi) % chosen.count
        for variant in Array(chosen[shift...] + chosen[..<shift]) {
          let model: any ReasoningModel =
            variant.settings.provider == "anthropic"
            ? try ClaudeReasoningModel(settings: variant.settings, apiKey: store.secret(.anthropic), transport: meter)
            : try ChatCompletionsReasoningModel(
              settings: variant.settings, apiKey: store.secret(ChatCompletionsReasoningModel.secretKey(for: variant.settings)),
              transport: meter)
          var context = fixture.context
          if !variant.screenshot { context.screenshot = nil }
          await meter.reset()
          let start = ContinuousClock.now
          var call = Call(variant: variant.name, fixture: fixture.id, ms: 0, usage: .init())
          do {
            let plan = try await model.plan(request: fixture.request, context: context)
            call.plan = plan
            call.checkProblem = fixture.check(plan)
          } catch {
            call.error = "\(error)"
          }
          call.ms = ms(ContinuousClock.now - start)
          call.usage = await meter.total()
          calls.append(call)
          let mark = call.error != nil ? "ERR" : (call.checkProblem != nil ? "chk" : "ok ")
          if let p = await meter.provider() { print("     via \(p)") }
          print(String(format: "  r%d %-10@ %-20@ %5d ms %@ in %d+%d out %d", rep, fixture.id as NSString, variant.name as NSString,
                       call.ms, mark, call.usage.input, call.usage.cacheRead, call.usage.output))
          if let e = call.error { print("     error: \(e)") }
          if let c = call.checkProblem { print("     check: \(c)") }
        }
      }
    }
    report(calls, variants: chosen)
    if args.has("show") { show(calls, fixtures: fixtures, variants: chosen) }
    if let out = args["out"] { try write(calls, to: URL(fileURLWithPath: out)) }
  }

  static func percentile(_ values: [Int], _ p: Double) -> Int {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let rank = Int((p * Double(sorted.count - 1)).rounded())
    return sorted[rank]
  }

  static func report(_ calls: [Call], variants: [BenchVariant]) {
    print("\nvariant               n  plans  checks   p50 ms   p90 ms   in    cache   out   $/call")
    for v in variants {
      let mine = calls.filter { $0.variant == v.name }
      let n = Double(max(mine.count, 1))
      let (pin, pout) = prices[v.settings.modelId] ?? (0, 0)
      let cost = mine.reduce(0.0) { acc, c in
        let u = c.usage
        return acc + (Double(u.input) * pin + Double(u.cacheRead) * pin * 0.1 + Double(u.cacheWrite) * pin * 1.25 + Double(u.output) * pout) / 1e6
      }
      let line = String(
        format: "%-20@ %2d  %5d  %6d  %7d  %7d  %5.0f  %5.0f  %4.0f  %.4f",
        v.name as NSString, mine.count, mine.filter { $0.plan != nil }.count,
        mine.filter { $0.plan != nil && $0.checkProblem == nil }.count,
        percentile(mine.map(\.ms), 0.5), percentile(mine.map(\.ms), 0.9),
        Double(mine.map(\.usage.input).reduce(0, +)) / n, Double(mine.map(\.usage.cacheRead).reduce(0, +)) / n,
        Double(mine.map(\.usage.output).reduce(0, +)) / n, cost / n)
      print(line)
    }
  }

  static func describe(_ plan: Plan) -> [String] {
    plan.steps.map { s in
      let a = s.action
      let arg = [a.bundleId, a.appName, a.keys, a.text.map { "\"\($0)\"" }, a.value, a.url, a.path?.joined(separator: ">")]
        .compactMap { $0 }.joined(separator: " ")
      return "\(s.id) [\(s.risk.rawValue)] \(a.kind.rawValue) \(arg)\(s.target.map { " → \($0.description)" } ?? "")"
    }
  }

  static func show(_ calls: [Call], fixtures: [BenchFixture], variants: [BenchVariant]) {
    for f in fixtures {
      print("\n### \(f.id): \(f.request)")
      for v in variants {
        guard let c = calls.first(where: { $0.fixture == f.id && $0.variant == v.name }) else { continue }
        print("  [\(v.name)] \(c.ms) ms\(c.checkProblem.map { " CHECK: \($0)" } ?? "")")
        if let plan = c.plan { describe(plan).forEach { print("    \($0)") } } else { print("    error: \(c.error ?? "?")") }
      }
    }
  }

  static func write(_ calls: [Call], to url: URL) throws {
    let rows: [[String: Any]] = calls.map { c in
      var row: [String: Any] = [
        "variant": c.variant, "fixture": c.fixture, "ms": c.ms, "input": c.usage.input,
        "cacheRead": c.usage.cacheRead, "cacheWrite": c.usage.cacheWrite, "output": c.usage.output,
      ]
      if let p = c.plan { row["plan"] = describe(p) }
      if let e = c.error { row["error"] = e }
      if let k = c.checkProblem { row["check"] = k }
      return row
    }
    try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    print("wrote \(url.path)")
  }
}

/// Sums the `usage` of every response, including validation retries.
actor UsageMeterState {
  var total = ClaudeReasoningModel.Usage()
  func reset() { total = .init() }
  func add(_ u: ClaudeReasoningModel.Usage) { total += u }
}

actor UsageMeterProvider {
  var value: String?
  func set(_ v: String) { value = v }
}

final class UsageMeter: HTTPTransport, Sendable {
  private let inner = URLSessionTransport()
  private let state = UsageMeterState()
  private let lastProvider = UsageMeterProvider()
  func provider() async -> String? { await lastProvider.value }

  func total() async -> ClaudeReasoningModel.Usage { await state.total }
  func reset() async { await state.reset() }

  func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    let response = try await inner.send(request)
    if let v = try? JSONDecoder().decode(JSONValue.self, from: response.body), let p = v["provider"]?.stringValue {
      await lastProvider.set(p)
    }
    if let u = ClaudeReasoningModel.usage(in: response.body) ?? ChatCompletionsReasoningModel.usage(in: response.body) {
      await state.add(u)
    }
    return response
  }
}

// MARK: Fixtures (benchmark tasks §10 and real requests from the decision log)

extension PlanBench {
  static func has(_ plan: Plan, _ predicate: (Step) -> Bool) -> Bool { plan.steps.contains(where: predicate) }

  static func opens(_ plan: Plan, _ names: [String]) -> Bool {
    has(plan) { s in
      s.action.kind == .openApp
        && names.contains { n in
          (s.action.bundleId ?? "").localizedCaseInsensitiveContains(n) || (s.action.appName ?? "").localizedCaseInsensitiveContains(n)
        }
    }
  }

  static func writes(_ plan: Plan, _ text: String) -> Bool {
    has(plan) { s in
      [s.action.text, s.action.value, s.action.url].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(text) }
    }
  }

  static func keys(_ plan: Plan, _ chord: String) -> Bool {
    has(plan) { $0.action.kind == .key && ($0.action.keys ?? "").replacingOccurrences(of: " ", with: "").lowercased() == chord }
  }

  static func fixtures(image: ImageAsset?, filter: String?) -> [BenchFixture] {
    let now = Date()
    func ctx(_ app: String, _ title: String?, _ elements: [String], running: [String] = []) -> ReasoningContext {
      ReasoningContext(
        frontmostApp: app, windowTitle: title,
        runningApps: Array(Set(["Finder", app] + running)).sorted(), visibleElements: elements, screenshot: image,
        locale: "de", now: now)
    }
    let finder = [
      "AXMenuBarItem 'Ablage' · Menüleiste", "AXMenuBarItem 'Bearbeiten' · Menüleiste", "AXMenuBarItem 'Gehe zu' · Menüleiste",
      "AXButton 'Zurück' · Symbolleiste · x=120,y=60", "AXTextField 'Suchen' · Symbolleiste · x=900,y=60",
      "AXRow 'Schreibtisch' · Seitenleiste · x=60,y=160", "AXRow 'Downloads' · Seitenleiste · x=60,y=184",
      "AXRow 'Dokumente' · Seitenleiste · x=60,y=208", "AXCell 'Rechnung.pdf' · Liste · x=400,y=160",
    ]
    let all: [BenchFixture] = [
      BenchFixture(
        id: "notes", request: "Neue Notiz „Einkauf“ mit drei Zeilen: Milch, Brot, Eier",
        context: ctx("Finder", "Schreibtisch", finder, running: ["Notizen"])
      ) { p in
        opens(p, ["Notes", "Notizen"]) && writes(p, "Milch") ? nil : "no open Notes + type Milch"
      },
      BenchFixture(
        id: "textedit", request: "Neues TextEdit-Dokument mit dem Text Hallo Welt, als test.txt auf dem Schreibtisch sichern",
        context: ctx("Finder", "Schreibtisch", finder)
      ) { p in
        guard opens(p, ["TextEdit"]), writes(p, "Hallo Welt") else { return "no open TextEdit + type Hallo Welt" }
        return keys(p, "cmd+s") || has(p, { $0.action.kind == .menu }) ? nil : "no save"
      },
      BenchFixture(
        id: "finder", request: "Lege im Downloads-Ordner einen Ordner Reflex-Test an",
        context: ctx("Finder", "Schreibtisch", finder)
      ) { p in
        writes(p, "Reflex-Test") ? nil : "folder name never typed"
      },
      BenchFixture(
        id: "settings", request: "Öffne in den Systemeinstellungen die Seite Bildschirm",
        context: ctx("Finder", "Schreibtisch", finder)
      ) { p in
        opens(p, ["systempreferences", "Systemeinstellungen", "System Settings"]) || has(p, { ($0.action.url ?? "").contains("x-apple.systempreferences") })
          ? nil : "System Settings never opened"
      },
      BenchFixture(
        id: "calendar", request: "Leg im Kalender morgen um 10 Uhr einen Termin Test an",
        context: ctx("Finder", "Schreibtisch", finder, running: ["Kalender"])
      ) { p in
        guard opens(p, ["iCal", "Kalender", "Calendar"]) else { return "Calendar never opened" }
        return writes(p, "Test") ? nil : "title never typed"
      },
      BenchFixture(
        id: "mail", request: "Schreib einen Mail-Entwurf an mich selbst mit Betreff Test, aber nicht senden",
        context: ctx("Finder", "Schreibtisch", finder, running: ["Mail"])
      ) { p in
        guard opens(p, ["mail"]) else { return "Mail never opened" }
        let sends = has(p) { s in
          keys(Plan(goal: "", steps: [s]), "cmd+shift+d") || (s.action.path ?? []).contains { $0.localizedCaseInsensitiveContains("senden") }
        }
        return sends ? "plan sends the draft" : nil
      },
      BenchFixture(
        id: "obsidian", request: "Öffne obisidian tab",
        context: ctx("Terminal", "reflex — zsh", ["AXMenuBarItem 'Shell' · Menüleiste", "AXTextArea 'Shell' · x=500,y=400"], running: ["Obsidian", "Google Chrome"])
      ) { p in
        guard opens(p, ["obsidian"]) else { return "Obsidian never opened" }
        return keys(p, "cmd+t") || has(p, { $0.action.kind == .press || $0.action.kind == .menu }) ? nil : "no new tab"
      },
      BenchFixture(
        id: "chrome-close", request: "tab schließen in chrome",
        context: ctx("Google Chrome", "Neuer Tab", [
          "AXMenuBarItem 'Datei' · Menüleiste", "AXTabGroup · x=400,y=20", "AXRadioButton 'Neuer Tab' · Tabs · x=200,y=20",
          "AXRadioButton 'GitHub' · Tabs · x=400,y=20", "AXButton 'Tab schließen' · Tabs · x=290,y=20", "AXTextField 'Adressleiste' · x=600,y=60",
        ])
      ) { p in
        keys(p, "cmd+w") || has(p, { ($0.target?.description ?? "").localizedCaseInsensitiveContains("schließen") }) ? nil : "no close"
      },
      BenchFixture(
        id: "summary", request: "öffne orf.at und fasse mir die erste Story zusammen",
        context: ctx("Finder", "Schreibtisch", finder, running: ["Google Chrome"])
      ) { p in
        guard let g = p.steps.firstIndex(where: { $0.action.kind == .generate }) else { return "no generate" }
        return p.steps[g...].contains { $0.action.kind == .show && ($0.action.text ?? "").contains("{{") } ? nil : "no show of the result"
      },
      BenchFixture(
        id: "summary-chat", request: "Fasse den Artikel zusammen und schreib das Lion auf WhatsApp, aber nicht senden",
        context: ctx("Google Chrome", "Fahrplan: Österreich will wieder Strom exportieren - news.ORF.at", [], running: ["Google Chrome", "WhatsApp"])
      ) { p in
        guard let g = p.steps.firstIndex(where: { $0.action.kind == .generate }) else { return "no generate" }
        return p.steps[g...].contains { $0.action.kind == .type && ($0.action.text ?? "").contains("{{") } ? nil : "generated text never typed"
      },
      BenchFixture(
        id: "tidy", request: "Räume diesen Ordner auf",
        context: ctx("Finder", "Downloads", finder, running: ["Google Chrome"])
      ) { p in
        p.steps.contains { $0.action.kind == .terminal } ? nil : "no terminal step"
      },
      BenchFixture(
        id: "calendar-read", request: "Was steht morgen in meinem Kalender?",
        context: ctx("Finder", "Schreibtisch", finder, running: ["Calendar"])
      ) { p in
        guard p.steps.contains(where: { $0.action.kind == .generate }) else { return "no generate" }
        return p.steps.contains { $0.action.keys == "cmd+0" } ? "wrong shortcut cmd+0" : nil
      },
      BenchFixture(
        id: "safari", request: "Öffne apple.com in Safari",
        context: ctx("Finder", "Schreibtisch", finder, running: ["Safari"])
      ) { p in
        writes(p, "apple.com") ? nil : "URL never used"
      },
    ]
    guard let filter else { return all }
    let ids = Set(filter.split(separator: ",").map(String.init))
    return all.filter { ids.contains($0.id) }
  }
}

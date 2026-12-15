// swift-tools-version: 6.2
import PackageDescription

// Reflex: all logic lives in this package. The XcodeGen App target (`project.yml`) only links
// `ReflexApp`, embeds the `reflex-driver` helper from `Vendor/AtdDriver` in `Contents/MacOS`,
// and supplies bundle, Info.plist, entitlements and signing.
//
// Platform split (see docs/DECISIONS.md):
// - `ReflexCore`, `Perception`, `Actuation`, `DriverHost`, `Minds` and the CLI tools build on
//   every platform. Their Apple-only parts (ScreenCaptureKit, NSWorkspace, Keychain, os.Logger,
//   process spawning) sit behind `#if canImport(...)`. This keeps the core unit-testable on Linux.
// - `OverlayUI`, `InputUI`, `ReflexApp` and the third-party UI/voice packages are only declared on
//   macOS, so `swift build` / `swift test` work on Linux without fetching them.

let strict: [SwiftSetting] = [
  .enableUpcomingFeature("InferIsolatedConformances")
]

let kit: Target.Dependency = .product(name: "AIComputerDriverKit", package: "AtdDriver")

var products: [Product] = [
  .library(name: "ReflexCore", targets: ["ReflexCore"]),
  .library(name: "Perception", targets: ["Perception"]),
  .library(name: "Actuation", targets: ["Actuation"]),
  .library(name: "DriverHost", targets: ["DriverHost"]),
  .library(name: "Minds", targets: ["Minds"]),
  .executable(name: "reflex-driverctl", targets: ["ReflexDriverCtl"]),
  .executable(name: "reflex-smoke", targets: ["ReflexSmoke"]),
  .executable(name: "reflex-replay", targets: ["ReflexReplay"]),
]

var dependencies: [Package.Dependency] = [
  .package(path: "Vendor/AtdDriver")
]

var targets: [Target] = [
  // Models (plan, questions, answers, transcript), the three model protocols (§11), settings,
  // escalation rules, orchestrator, decision log, live transcription loop. Foundation only.
  .target(name: "ReflexCore", dependencies: [kit], swiftSettings: strict),
  // CandidateBuilder (pure), screenshot scaling math (pure), ScreenCaptureService (macOS).
  .target(name: "Perception", dependencies: ["ReflexCore", "DriverHost", kit], swiftSettings: strict),
  // Plan action -> driver primitive (pure), NSWorkspace system actions (macOS).
  .target(name: "Actuation", dependencies: ["ReflexCore", "DriverHost", kit], swiftSettings: strict),
  // Host side of the driver process, adapted from Atd's DriverClient/DriverProcess.
  .target(name: "DriverHost", dependencies: ["ReflexCore", kit], swiftSettings: strict),
  // Provider adapters behind DecisionModel (Jev) and ReasoningModel (Claude).
  .target(name: "Minds", dependencies: ["ReflexCore"], swiftSettings: strict),

  .executableTarget(name: "ReflexDriverCtl", dependencies: ["DriverHost", kit]),
  // Test helper: speaks the driver protocol without touching AX (see DriverHostTests).
  .executableTarget(name: "FakeReflexDriver", dependencies: [kit]),
  .executableTarget(name: "ReflexSmoke", dependencies: ["Minds", "ReflexCore"]),
  .executableTarget(name: "ReflexReplay", dependencies: ["Minds", "ReflexCore"]),

  .testTarget(name: "ReflexCoreTests", dependencies: ["ReflexCore", kit]),
  .testTarget(name: "PerceptionTests", dependencies: ["Perception", "ReflexCore", kit]),
  .testTarget(name: "ActuationTests", dependencies: ["Actuation", "ReflexCore", kit]),
  .testTarget(name: "DriverHostTests", dependencies: ["DriverHost", "FakeReflexDriver", kit]),
  .testTarget(
    name: "MindsTests", dependencies: ["Minds", "ReflexCore"], resources: [.copy("Fixtures")]),
]

#if os(macOS)
dependencies += [
  .package(path: "Vendor/OCUCursor"),
  // Global hot keys and the recorder UI (MIT). Pinned exactly.
  .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "1.10.0"),
  // Cohere Transcribe 2.0 Nano + Silero VAD on Core ML (Apache-2.0). Pinned to a commit: the
  // last release (v0.18.7) predates the 2.0 Nano support. Traits off: no TTS, no diarizer, no
  // NeMo text-processing binary (ASR/VAD only).
  .package(
    url: "https://github.com/FluidInference/FluidAudio",
    revision: "e2097ea7cca9e1457c927d16e3aea97053f0e3b0", traits: []),
]
products += [
  .library(name: "OverlayUI", targets: ["OverlayUI"]),
  .library(name: "InputUI", targets: ["InputUI"]),
  .library(name: "ReflexApp", targets: ["ReflexApp"]),
]
targets += [
  .target(
    name: "OverlayUI",
    dependencies: ["ReflexCore", kit, .product(name: "OCUCursor", package: "OCUCursor")],
    swiftSettings: strict),
  .target(
    name: "InputUI",
    dependencies: [
      "ReflexCore",
      .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
      .product(name: "FluidAudio", package: "FluidAudio"),
    ],
    swiftSettings: strict),
  // The app itself: lifecycle, onboarding, settings window, wiring of all modules.
  .target(
    name: "ReflexApp",
    dependencies: [
      "ReflexCore", "Perception", "Actuation", "DriverHost", "Minds", "OverlayUI", "InputUI",
      kit, .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
      .product(name: "OCUCursor", package: "OCUCursor"),
    ],
    swiftSettings: strict),
]
#endif

let package = Package(
  name: "Reflex",
  platforms: [.macOS(.v26)],
  products: products,
  dependencies: dependencies,
  targets: targets,
  swiftLanguageModes: [.v6]
)

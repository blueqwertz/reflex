// swift-tools-version: 6.2
import PackageDescription

// Vendored computer-use driver from Atd (https://github.com/JUNERDD/Atd, MIT), see UPSTREAM.md.
// Target settings mirror upstream `apps/macos/Package.swift`: the driver targets get no
// `swiftSettings` (nonisolated by default, deliberately NOT main-actor), Swift 6 language mode.
//
// `AIComputerDriverKit` is Foundation-only and builds everywhere (also on Linux, where Reflex's
// own logic is unit-tested). The engine and the `reflex-driver` executable need AppKit,
// ApplicationServices and CoreGraphics and are therefore only declared on macOS.

var products: [Product] = [
  .library(name: "AIComputerDriverKit", targets: ["AIComputerDriverKit"])
]
var targets: [Target] = [
  .target(name: "AIComputerDriverKit")
]

#if os(macOS)
products += [
  .library(name: "AIComputerDriver", targets: ["AIComputerDriver"]),
  // Upstream: `atd-computer-driver` (target `AtdComputerDriverCLI`).
  .executable(name: "reflex-driver", targets: ["ReflexDriverCLI"]),
]
targets += [
  .target(name: "AIComputerDriver", dependencies: ["AIComputerDriverKit"]),
  .executableTarget(name: "ReflexDriverCLI", dependencies: ["AIComputerDriver"]),
]
#endif

let package = Package(
  name: "AtdDriver",
  platforms: [.macOS(.v15)],
  products: products,
  targets: targets,
  swiftLanguageModes: [.v6]
)

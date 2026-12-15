// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Reflex",
  platforms: [.macOS(.v26)],
  products: [
    .library(name: "DriverHost", targets: ["DriverHost"]),
    .executable(name: "reflex-driverctl", targets: ["ReflexDriverCtl"]),
  ],
  dependencies: [
    .package(path: "Vendor/AtdDriver")
  ],
  targets: [
    .target(
      name: "DriverHost",
      dependencies: [.product(name: "AIComputerDriverKit", package: "AtdDriver")]),
    .executableTarget(
      name: "ReflexDriverCtl",
      dependencies: ["DriverHost", .product(name: "AIComputerDriverKit", package: "AtdDriver")]),
  ],
  swiftLanguageModes: [.v6]
)

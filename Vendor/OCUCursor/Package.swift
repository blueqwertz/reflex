// swift-tools-version: 6.2
// Vendored from open-computer-use (9cd68cd). See UPSTREAM.md.
import PackageDescription

let package = Package(
    name: "OCUCursor",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OCUCursor", targets: ["OCUCursor"]),
    ],
    targets: [
        // REFLEX PATCH: bundles the OpenAra cursor glyph (MIT, see LICENSE-OpenAra).
        .target(name: "OCUCursor", path: "Sources/OCUCursor", resources: [.process("Resources")]),
    ]
)

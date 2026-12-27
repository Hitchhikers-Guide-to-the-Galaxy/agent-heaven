// swift-tools-version: 5.9
// A small local server that lets the hub, or any program on this Mac, ask
// Apple's on-device language model for a reply. See docs/apple-engine.md.
//
// It has no dependencies: nothing is downloaded to build it.
import PackageDescription

let package = Package(
    name: "apple-engine",
    // The on-device model's framework needs macOS 26 or later.
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(name: "apple-engine", path: "Sources/apple-engine")
    ]
)

// swift-tools-version:6.0
import PackageDescription

// The package declares no dependencies on purpose: `nix build` runs in a
// sandbox that cannot fetch packages, so everything is written by hand.
let package = Package(
    name: "pingu",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PinguCore", targets: ["PinguCore"]),
        .executable(name: "pingu", targets: ["pingu"]),
        .executable(name: "pingud", targets: ["pingud"]),
    ],
    targets: [
        // PinguCore must build on Linux. It may import only Foundation,
        // Dispatch, and the C library. macOS-only code belongs in PinguMac.
        .target(name: "PinguCore"),
        // PinguMac holds the macOS overlay, sounds, focus, and launchd agent.
        // Its AppKit code sits inside `#if canImport(AppKit)`, so the target
        // still compiles elsewhere with only its Foundation-only logic.
        .target(name: "PinguMac", dependencies: ["PinguCore"]),
        .executableTarget(
            name: "pingu",
            dependencies: ["PinguCore", .target(name: "PinguMac", condition: .when(platforms: [.macOS]))]),
        .executableTarget(
            name: "pingud",
            dependencies: ["PinguCore", .target(name: "PinguMac", condition: .when(platforms: [.macOS]))]),
        .testTarget(name: "PinguCoreTests", dependencies: ["PinguCore"]),
        .testTarget(name: "PinguMacTests", dependencies: ["PinguMac", "PinguCore"]),
    ],
    swiftLanguageModes: [.v6]
)

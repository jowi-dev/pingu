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
        .executableTarget(name: "pingu", dependencies: ["PinguCore"]),
        .executableTarget(name: "pingud", dependencies: ["PinguCore"]),
        .testTarget(name: "PinguCoreTests", dependencies: ["PinguCore"]),
    ],
    swiftLanguageModes: [.v6]
)

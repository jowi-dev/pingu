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
        // PinguOverlay holds the overlay logic that needs no screen: line
        // formatting, dimming, themes, and the event stack. It uses only
        // Foundation, so the macOS and Linux overlays share it.
        .target(name: "PinguOverlay", dependencies: ["PinguCore"]),
        // PinguMac holds the macOS overlay, sounds, focus, and launchd agent.
        // Its AppKit code sits inside `#if canImport(AppKit)`, so the target
        // still compiles elsewhere with only its Foundation-only logic.
        .target(name: "PinguMac", dependencies: ["PinguCore", "PinguOverlay"]),
        // PinguLinux holds the Linux desktop notifications, sounds, and
        // systemd user unit. It uses only Foundation and runs external tools,
        // so it should compile on macOS too.
        .target(name: "PinguLinux", dependencies: ["PinguCore", "PinguOverlay"]),
        // The Linux overlay draws with GTK 4 and gtk4-layer-shell. The flake
        // passes their compiler and linker flags (see gtkFlags in flake.nix),
        // because SwiftPM cannot read them from nixpkgs' .pc files. Only
        // pingud on Linux depends on it, so macOS never builds it.
        .systemLibrary(name: "CGtk"),
        .systemLibrary(name: "CGtkLayerShell"),
        .target(name: "PinguLinuxOverlay", dependencies: ["PinguLinux", "CGtk", "CGtkLayerShell"]),
        .executableTarget(
            name: "pingu",
            dependencies: [
                "PinguCore",
                .target(name: "PinguMac", condition: .when(platforms: [.macOS])),
                .target(name: "PinguLinux", condition: .when(platforms: [.linux])),
            ]),
        .executableTarget(
            name: "pingud",
            dependencies: [
                "PinguCore",
                .target(name: "PinguMac", condition: .when(platforms: [.macOS])),
                .target(name: "PinguLinux", condition: .when(platforms: [.linux])),
                .target(name: "PinguLinuxOverlay", condition: .when(platforms: [.linux])),
            ]),
        .testTarget(name: "PinguCoreTests", dependencies: ["PinguCore"]),
        .testTarget(name: "PinguMacTests", dependencies: ["PinguMac", "PinguCore"]),
        .testTarget(name: "PinguLinuxTests", dependencies: ["PinguLinux", "PinguCore", "PinguOverlay"]),
    ],
    swiftLanguageModes: [.v6]
)

// swift-tools-version:5.9
// Animation Studio ⭐ — HCG animation creation app and its shared playback engine.
//
//   HCGAnimationCore      — document model, math, evaluation, picking, undo, project storage (Foundation only)
//   HCGAnimationPackage   — versioned runtime package export / validated import (Foundation only)
//   HCGAnimationPlayback  — playback state machine + embeddable AnimationPlayer API (Foundation only)
//   HCGServerBridge       — HCG Server adapter contract (unconfigured by default; Foundation only)
//   HCGAnimationRenderer  — Metal renderer + SwiftUI viewport (macOS only)
//   AnimationStudio       — the editor app (macOS only)
//   AnimationPlayerSample — minimal player app showing the integration contract (macOS only)
//   hcganim               — command-line tool: sample project, export, validate, simulate (all platforms)
//
// The Foundation-only modules and their tests also build on Linux so the engine can be
// verified in CI containers without a Mac. The renderer and apps require macOS 14+.
import PackageDescription

var products: [Product] = [
    .library(name: "HCGAnimationCore", targets: ["HCGAnimationCore"]),
    .library(name: "HCGAnimationPackage", targets: ["HCGAnimationPackage"]),
    .library(name: "HCGAnimationPlayback", targets: ["HCGAnimationPlayback"]),
    .library(name: "HCGServerBridge", targets: ["HCGServerBridge"]),
    .executable(name: "hcganim", targets: ["hcganim"]),
]

var targets: [Target] = [
    .target(name: "HCGAnimationCore", path: "Sources/HCGAnimationCore"),
    .target(name: "HCGAnimationPackage", dependencies: ["HCGAnimationCore"], path: "Sources/HCGAnimationPackage"),
    .target(name: "HCGAnimationPlayback", dependencies: ["HCGAnimationCore", "HCGAnimationPackage"], path: "Sources/HCGAnimationPlayback"),
    .target(name: "HCGServerBridge", path: "Sources/HCGServerBridge"),
    .executableTarget(
        name: "hcganim",
        dependencies: ["HCGAnimationCore", "HCGAnimationPackage", "HCGAnimationPlayback"],
        path: "Sources/hcganim"
    ),
    .testTarget(name: "HCGAnimationCoreTests", dependencies: ["HCGAnimationCore"], path: "Tests/HCGAnimationCoreTests"),
    .testTarget(
        name: "HCGAnimationPackageTests",
        dependencies: ["HCGAnimationCore", "HCGAnimationPackage"],
        path: "Tests/HCGAnimationPackageTests"
    ),
    .testTarget(
        name: "HCGAnimationPlaybackTests",
        dependencies: ["HCGAnimationCore", "HCGAnimationPackage", "HCGAnimationPlayback"],
        path: "Tests/HCGAnimationPlaybackTests"
    ),
    .testTarget(name: "HCGServerBridgeTests", dependencies: ["HCGServerBridge"], path: "Tests/HCGServerBridgeTests"),
]

#if os(macOS)
products += [
    .library(name: "HCGAnimationRenderer", targets: ["HCGAnimationRenderer"]),
    .executable(name: "AnimationStudio", targets: ["AnimationStudio"]),
    .executable(name: "AnimationPlayerSample", targets: ["AnimationPlayerSample"]),
]
targets += [
    .target(
        name: "HCGAnimationRenderer",
        dependencies: ["HCGAnimationCore", "HCGAnimationPlayback"],
        path: "Sources/HCGAnimationRenderer"
    ),
    .executableTarget(
        name: "AnimationStudio",
        dependencies: [
            "HCGAnimationCore", "HCGAnimationPackage", "HCGAnimationPlayback",
            "HCGAnimationRenderer", "HCGServerBridge",
        ],
        path: "Sources/AnimationStudio"
    ),
    .executableTarget(
        name: "AnimationPlayerSample",
        dependencies: ["HCGAnimationCore", "HCGAnimationPackage", "HCGAnimationPlayback", "HCGAnimationRenderer"],
        path: "Sources/AnimationPlayerSample"
    ),
]
#endif

let package = Package(
    name: "AnimationStudio",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)

// swift-tools-version: 6.0
import PackageDescription

let strict: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "Tactile",
    // iOS: only TactileCore, TactileHaptics, CompanionFormat and HapticPreviewKit are built for the
    // iPhone app in iOS/; every other target is macOS-only.
    platforms: [.macOS(.v15), .iOS("27.0")],
    products: [
        .library(name: "TactileCore", targets: ["TactileCore"]),
        .library(name: "TactileTransport", targets: ["TactileTransport"]),
        .library(name: "TactileHaptics", targets: ["TactileHaptics"]),
        .library(name: "TactileBridge", targets: ["TactileBridge"]),
        .library(name: "Tactile", targets: ["Tactile"]),
        // Haptic Preview (iPhone): capture bundle types and the playback, trigger and calibration logic.
        .library(name: "CompanionFormat", targets: ["CompanionFormat"]),
        .library(name: "HapticPreviewKit", targets: ["HapticPreviewKit"]),
        // System audio → haptics via ScreenCaptureKit (needs Screen Recording permission).
        .library(name: "TactileSystemAudio", targets: ["TactileSystemAudio"]),
        // EXPERIMENTAL (gate 6): speaker / mic audio research.
        .library(name: "TactileAudio", targets: ["TactileAudio"]),
        // C ABI for engines and non-Swift hosts. Header: Sources/CTactileHeaders/include/tactile.h
        .library(name: "CTactile", type: .dynamic, targets: ["TactileCABI"]),
        .executable(name: "tactilectl", targets: ["tactilectl"]),
        .executable(name: "tactile-probe", targets: ["tactile-probe"]),
    ],
    targets: [
        // Pure protocol logic. No I/O, no platform frameworks, no dependencies.
        .target(name: "TactileCore", swiftSettings: strict),
        .target(
            name: "TactileTransport",
            dependencies: ["TactileCore"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("CoreHID"), .linkedFramework("IOKit")]
        ),
        .target(
            name: "TactileHaptics",
            dependencies: ["TactileCore"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("AVFAudio")]
        ),
        .target(
            name: "TactileSystemAudio",
            dependencies: ["TactileHaptics"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("ScreenCaptureKit"), .linkedFramework("CoreMedia"), .linkedFramework("CoreGraphics")]
        ),
        .target(
            name: "TactileAudio",
            dependencies: ["TactileCore"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("AVFAudio"), .linkedFramework("AudioToolbox")]
        ),
        .target(
            name: "TactileBridge",
            dependencies: ["TactileCore", "TactileTransport"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("GameController")]
        ),
        // Capture bundle manifest, validator and the files Haptic Preview writes. Foundation and CryptoKit only.
        .target(name: "CompanionFormat", swiftSettings: strict),
        // Haptic Preview's logic: clip loading, Core Haptics plans, trigger mapping, calibration host.
        .target(
            name: "HapticPreviewKit",
            dependencies: ["TactileCore", "TactileHaptics", "CompanionFormat"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("GameController"), .linkedFramework("CoreHaptics")]
        ),
        // High-level facade: one Controller object tying transport, haptics and bridge together.
        .target(
            name: "Tactile",
            dependencies: ["TactileCore", "TactileTransport", "TactileHaptics", "TactileBridge", "TactileAudio"],
            swiftSettings: strict
        ),
        .target(name: "CTactileHeaders"),
        .target(name: "TactileCABI", dependencies: ["Tactile", "CTactileHeaders"], swiftSettings: strict),
        .executableTarget(name: "tactilectl", dependencies: ["Tactile"], swiftSettings: strict),
        .executableTarget(
            name: "tactile-probe",
            dependencies: ["TactileCore", "TactileTransport"],
            swiftSettings: strict,
            linkerSettings: [.linkedFramework("GameController")]
        ),
        .testTarget(name: "TactileCLITests", dependencies: ["tactilectl"], swiftSettings: strict),
        .testTarget(name: "TactileTests", dependencies: ["Tactile", "TactileTransport", "TactileCore", "TactileBridge", "TactileCABI", "CTactileHeaders"], swiftSettings: strict),
        .testTarget(name: "TactileCoreTests", dependencies: ["TactileCore"], swiftSettings: strict),
        .testTarget(name: "TactileAudioTests", dependencies: ["TactileAudio", "TactileCore"], swiftSettings: strict),
        .testTarget(name: "TactileSystemAudioTests", dependencies: ["TactileSystemAudio", "TactileHaptics"], swiftSettings: strict),
        .testTarget(name: "TactileHapticsTests", dependencies: ["TactileHaptics", "TactileCore"], swiftSettings: strict),
        .testTarget(name: "CompanionFormatTests", dependencies: ["CompanionFormat"], swiftSettings: strict),
        .testTarget(name: "HapticPreviewKitTests", dependencies: ["HapticPreviewKit", "CompanionFormat", "TactileHaptics", "TactileCore"], swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)

// swift-tools-version: 6.2
import PackageDescription

// VaultCore is nonisolated by default (explicit actors); the UI targets run on
// the main actor by default.
let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "VaultKit",
    defaultLocalization: "en",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "VaultCore", targets: ["VaultCore"]),
        .library(name: "VaultUI", targets: ["VaultUI"]),
        .library(name: "VaultReaderWeb", targets: ["VaultReaderWeb"]),
        // The voice room of «Смотреть вместе» (the LiveKit Swift SDK, the app's first third-party code). Only the
        // app links it and hands it to VaultUI (`AppModel.togetherRoom`), so VaultUI and its tests never load it.
        .library(name: "VaultVoice", targets: ["VaultVoice"]),
    ],
    dependencies: [
        // WebRTC and its Rust helper come with it as binary targets (LiveKitWebRTC, LiveKitFFI). Exact: a new
        // version is a decision (the store words, the encryption answer and the audio session are checked again).
        .package(url: "https://github.com/livekit/client-sdk-swift.git", exact: "2.21.0"),
    ],
    targets: [
        .target(name: "VaultCore"),
        .target(
            name: "VaultUI",
            dependencies: ["VaultCore", "VaultReaderWeb"],
            resources: [.copy("Resources/Demo"), .process("Resources/Media.xcassets")],
            swiftSettings: mainActorByDefault
        ),
        // iOS only: on the Mac the target is empty, so `swift test` builds no WebRTC.
        .target(
            name: "VaultVoice",
            dependencies: [
                "VaultCore",
                .product(name: "LiveKit", package: "client-sdk-swift", condition: .when(platforms: [.iOS])),
            ]
        ),
        .target(
            name: "VaultReaderWeb",
            dependencies: ["VaultCore"],
            resources: [.copy("Resources/reader")],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "VaultCoreTests",
            dependencies: ["VaultCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "VaultUITests",
            dependencies: ["VaultUI", "VaultCore", "VaultReaderWeb"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

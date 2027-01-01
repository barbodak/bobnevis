// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BobnevisKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BobnevisCore", targets: ["BobnevisCore"]),
        .library(name: "BobnevisStorage", targets: ["BobnevisStorage"]),
        .library(name: "BobnevisDictation", targets: ["BobnevisDictation"]),
        .library(name: "BobnevisIntegrations", targets: ["BobnevisIntegrations"]),
        .library(name: "BobnevisTelegram", targets: ["BobnevisTelegram"]),
        .executable(name: "bobnevis-mcp", targets: ["bobnevis-mcp"]),
        .executable(name: "bobnevis", targets: ["bobnevis-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "1.1.1"),
        .package(url: "https://github.com/alta/swift-opus", exact: "0.0.2"),
    ],
    targets: [
        .binaryTarget(name: "CTinyASR", path: "Vendor/CTinyASR.xcframework"),
        // Audio decoding, Persian text cleanup, engines, model management, streaming.
        .target(
            name: "BobnevisCore",
            dependencies: [
                "CTinyASR",
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "SpeakerKit", package: "WhisperKit"),
                .product(name: "Copus", package: "swift-opus"),
            ],
            resources: [.copy("Resources/mlx_helper.py"), .copy("Resources/TinyASR-LICENSE.txt")]
        ),
        // SwiftData models (projects, entries).
        .target(name: "BobnevisStorage", dependencies: ["BobnevisCore"]),
        // Typing text live into other apps.
        .target(name: "BobnevisDictation", dependencies: ["BobnevisCore"]),
        // Stable facade for add-ons (e.g. a future Telegram bot transcriber).
        .target(name: "BobnevisIntegrations", dependencies: ["BobnevisCore", "BobnevisStorage"], exclude: ["README.md"]),
        // Personal Telegram bot transcriber.
        .target(name: "BobnevisTelegram", dependencies: ["BobnevisCore", "BobnevisIntegrations"]),
        // Developer CLI for downloading models, transcribing and benchmarking.
        .executableTarget(name: "bobnevis-cli", dependencies: ["BobnevisCore"]),
        // MCP server: local speech-to-text as a tool for AI agents.
        .executableTarget(name: "bobnevis-mcp", dependencies: ["BobnevisCore"]),
        .testTarget(
            name: "BobnevisKitTests",
            dependencies: ["BobnevisCore", "BobnevisDictation", "BobnevisStorage", "BobnevisTelegram"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

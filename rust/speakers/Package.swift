// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BobnevisSpeakers", platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/argmaxinc/WhisperKit", exact:"1.1.1")],
    targets: [.executableTarget(name:"Voices", dependencies:[.product(name:"SpeakerKit", package:"WhisperKit")])]
)

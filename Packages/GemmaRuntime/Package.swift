// swift-tools-version: 5.9
import PackageDescription
import Foundation

// scripts/prepare-gemma-runtime.sh can prefetch the same verified iOS archive
// for an offline Xcode build or a network where SwiftPM downloads stall.
let local = "CLiteRTLM.xcframework"
let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let runtime: Target = FileManager.default.fileExists(atPath: directory.appendingPathComponent(local).path)
    ? .binaryTarget(name: "CLiteRTLM", path: local)
    : .binaryTarget(
        name: "CLiteRTLM",
        url: "https://github.com/google-ai-edge/LiteRT-LM/releases/download/v0.21.0/CLiteRTLM.xcframework.zip",
        checksum: "1bc82b9f478bd4dff4435adf8c23ebf499aa1891c44240a79476b916c7fa5ec5"
    )

// Pin Google's iOS artifact only. Neither macOS binaries nor model weights
// need to be downloaded by Xcode to build SaunaWise.
let package = Package(
    name: "GemmaRuntime",
    platforms: [.iOS(.v17)],
    products: [.library(name: "GemmaRuntime", targets: ["GemmaRuntime"])],
    targets: [
        runtime,
        .target(name: "GemmaRuntime", dependencies: ["CLiteRTLM"])
    ]
)

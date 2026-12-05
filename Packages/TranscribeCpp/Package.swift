// swift-tools-version: 5.9
import PackageDescription

// transcribe.cpp (https://github.com/anomalyco/transcribe.cpp, MIT) runs Parakeet. Sources/TranscribeCpp is its Swift
// wrapper as it ships; run build.sh once after cloning to build TranscribeCpp.xcframework, which isn't kept in git.
let package = Package(
    name: "TranscribeCpp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TranscribeCpp", targets: ["TranscribeCpp"]),
    ],
    targets: [
        .binaryTarget(name: "CTranscribe", path: "TranscribeCpp.xcframework"),
        .target(
            name: "TranscribeCpp",
            dependencies: ["CTranscribe"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
    ]
)

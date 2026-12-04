// swift-tools-version: 6.2
import PackageDescription

let mainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

/// Everything in Case except the app shell. Each module is one feature, and a module can only use
/// the ones it lists, so features can't reach into each other by accident.
let package = Package(
    name: "CaseKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "CaseKit", targets: [
            "CaseCore", "Safety", "Brain", "Notes", "Embeddings", "Capture",
            "Connections", "Meetings", "Hands", "Reminders", "Tools", "Input", "NotchUI", "Setup",
        ]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0"), traits: []),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.4.0"),
        // Tells the people in a meeting apart. Its default parts: Xcode builds a package without the options it asks
        // for, so asking for the speaker part alone leaves it out.
        .package(url: "https://github.com/FluidInference/FluidAudio", .upToNextMinor(from: "0.18.5")),
    ],
    targets: [
        .target(name: "CaseCore"),
        .target(name: "Safety", dependencies: ["CaseCore"]),
        .target(name: "Brain", dependencies: ["CaseCore"]),
        // Only the app uses Embeddings, so nothing else has to build MLX.
        .target(name: "Embeddings", dependencies: [
            "CaseCore",
            .product(name: "MLXEmbedders", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
            .product(name: "Tokenizers", package: "swift-transformers"),
        ]),
        .target(name: "Notes", dependencies: ["CaseCore", "Safety", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "Capture", dependencies: ["CaseCore", "Safety", "Notes", "Hands"]),
        .target(name: "Connections", dependencies: ["CaseCore", "Safety"]),
        .target(name: "Meetings", dependencies: ["CaseCore", "Input", "Safety", .product(name: "FluidAudio", package: "FluidAudio")]),
        .target(name: "Reminders", dependencies: ["CaseCore"]),
        .target(name: "Hands", dependencies: ["CaseCore", "Safety"]),
        .target(name: "Tools", dependencies: [
            "CaseCore", "Brain", "Notes", "Capture", "Connections", "Meetings", "Hands", "Reminders", "Safety",
        ]),
        .target(name: "Input", dependencies: ["CaseCore"], swiftSettings: mainActor),
        .target(name: "NotchUI", dependencies: ["CaseCore"], swiftSettings: mainActor),
        .target(name: "Setup", dependencies: ["CaseCore", "Safety", "Brain", "Hands", "NotchUI"], swiftSettings: mainActor),

        .testTarget(name: "CaseCoreTests", dependencies: ["CaseCore"]),
        .testTarget(name: "MeetingsTests", dependencies: ["Meetings", "Input", "CaseCore"]),
        .testTarget(name: "BrainTests", dependencies: ["Brain"], resources: [.copy("Fixtures")]),
        .testTarget(name: "SafetyTests", dependencies: ["Safety"]),
        .testTarget(name: "HandsTests", dependencies: ["Hands", "CaseCore"]),
        .testTarget(name: "InputTests", dependencies: ["Input"]),
        .testTarget(name: "NotesTests", dependencies: ["Notes", "CaseCore"]),
        .testTarget(name: "EmbeddingsTests", dependencies: ["Embeddings", "CaseCore", "Notes"]),
        .testTarget(name: "RemindersTests", dependencies: ["Reminders"]),
        .testTarget(name: "CaptureTests", dependencies: ["Capture", "Notes", "CaseCore", "Safety", "Brain"]),
        .testTarget(name: "ToolsTests", dependencies: ["Tools", "Brain", "CaseCore", "Hands", "Notes", "Reminders", "Meetings"]),
        .testTarget(name: "NotchUITests", dependencies: ["NotchUI"], swiftSettings: mainActor),
        .testTarget(name: "SetupTests", dependencies: ["Setup", "Brain", "CaseCore", "Hands", "NotchUI"], swiftSettings: mainActor),
    ]
)

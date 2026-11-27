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
            "Connections", "Meetings", "Hands", "Reminders", "Tools", "Input", "NotchUI",
        ]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
    ],
    targets: [
        .target(name: "CaseCore"),
        .target(name: "Safety", dependencies: ["CaseCore"]),
        .target(name: "Brain", dependencies: ["CaseCore"]),
        .target(name: "Embeddings", dependencies: ["CaseCore"]),
        .target(name: "Notes", dependencies: ["CaseCore", "Embeddings", "Safety", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "Capture", dependencies: ["CaseCore", "Safety"]),
        .target(name: "Connections", dependencies: ["CaseCore", "Safety"]),
        .target(name: "Meetings", dependencies: ["CaseCore"]),
        .target(name: "Reminders", dependencies: ["CaseCore"]),
        .target(name: "Hands", dependencies: ["CaseCore", "Safety"]),
        .target(name: "Tools", dependencies: [
            "CaseCore", "Brain", "Notes", "Capture", "Connections", "Meetings", "Hands", "Reminders", "Safety",
        ]),
        .target(name: "Input", dependencies: ["CaseCore"], swiftSettings: mainActor),
        .target(name: "NotchUI", dependencies: ["CaseCore"], swiftSettings: mainActor),

        .testTarget(name: "BrainTests", dependencies: ["Brain"], resources: [.copy("Fixtures")]),
        .testTarget(name: "SafetyTests", dependencies: ["Safety"]),
        .testTarget(name: "HandsTests", dependencies: ["Hands", "CaseCore"]),
        .testTarget(name: "InputTests", dependencies: ["Input"]),
        .testTarget(name: "NotesTests", dependencies: ["Notes"]),
        .testTarget(name: "RemindersTests", dependencies: ["Reminders"]),
        .testTarget(name: "ToolsTests", dependencies: ["Tools", "Brain", "CaseCore", "Hands", "Notes", "Reminders"]),
        .testTarget(name: "NotchUITests", dependencies: ["NotchUI"], swiftSettings: mainActor),
    ]
)

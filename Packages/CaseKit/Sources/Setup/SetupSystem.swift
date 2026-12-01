import AppKit
import Brain
import CoreGraphics
import Hands

/// What setup needs from the Mac: where each thing stands, asking for it, and opening what helps. The app uses
/// `live`; tests put in their own, so every step of setup can be tried without touching the Mac's permissions.
public struct SetupSystem {
    public var claudeStatus: () async -> ClaudeCLI.Status
    /// Checked without asking.
    public var state: (Permission) async -> PermissionState
    /// Asks the Mac's way: its pop-up, or System Settings. See `Permissions.ask`.
    public var ask: (Permission) async -> Asked
    public var isAvailable: (Permission) -> Bool
    /// Screen Recording only lets a Case opened after it was switched on see windows.
    public var screenAtLaunch: Bool
    public var installClaude: () -> Void
    public var openTerminal: () -> Void
    public var reopen: () -> Void
    /// What has to outlast a reopen.
    public var memory: SetupMemory

    public init(claudeStatus: @escaping () async -> ClaudeCLI.Status, state: @escaping (Permission) async -> PermissionState,
                ask: @escaping (Permission) async -> Asked, isAvailable: @escaping (Permission) -> Bool,
                screenAtLaunch: Bool, installClaude: @escaping () -> Void, openTerminal: @escaping () -> Void,
                reopen: @escaping () -> Void, memory: SetupMemory) {
        self.claudeStatus = claudeStatus
        self.state = state
        self.ask = ask
        self.isAvailable = isAvailable
        self.screenAtLaunch = screenAtLaunch
        self.installClaude = installClaude
        self.openTerminal = openTerminal
        self.reopen = reopen
        self.memory = memory
    }

    /// This Mac, as Case finds it at launch.
    public static func live() -> SetupSystem {
        SetupSystem(
            claudeStatus: { await ClaudeCLI.status() },
            state: { await Permissions.state(of: $0) },
            ask: { await Permissions.ask($0) },
            isAvailable: Permissions.isAvailable,
            screenAtLaunch: CGPreflightScreenCaptureAccess(),
            installClaude: { NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs/en/setup")!) },
            openTerminal: {
                NSWorkspace.shared.openApplication(at: URL(filePath: "/System/Applications/Utilities/Terminal.app"), configuration: .init())
            },
            reopen: reopenCase,
            memory: SetupMemory(defaults: .standard)
        )
    }

    /// Opens Case again once this one has quit: opened while it's still closing, the Mac would only bring the closing
    /// one forward. Gives up waiting after 10 seconds.
    private static func reopenCase() {
        let relaunch = Process()
        relaunch.executableURL = URL(filePath: "/bin/sh")
        let script = "i=0; while kill -0 \"$1\" 2>/dev/null && [ $i -lt 50 ]; do sleep 0.2; i=$((i+1)); done; /usr/bin/open \"$0\""
        relaunch.arguments = ["-c", script, Bundle.main.bundleURL.path, String(ProcessInfo.processInfo.processIdentifier)]
        try? relaunch.run()
        NSApp.terminate(nil)
    }
}

/// What setup keeps across a reopen: a question held until it's done, and which apps said yes. The app keeps it in
/// its settings; tests keep it in memory only, so they leave nothing behind.
public final class SetupMemory {
    private let defaults: UserDefaults?
    private var values: [String: Any] = [:]

    /// Kept in `defaults`, or with none, only while this lives.
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
    }

    func string(_ key: String) -> String? {
        defaults.map { $0.string(forKey: key) } ?? values[key] as? String
    }

    func bool(_ key: String) -> Bool {
        defaults.map { $0.bool(forKey: key) } ?? values[key] as? Bool ?? false
    }

    func strings(_ key: String) -> [String] {
        (defaults.map { $0.stringArray(forKey: key) } ?? values[key] as? [String]) ?? []
    }

    func set(_ value: Any?, for key: String) {
        if let defaults { defaults.set(value, forKey: key) } else { values[key] = value }
    }
}

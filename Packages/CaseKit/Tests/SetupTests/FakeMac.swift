import Brain
import Foundation
import Hands
import NotchUI
@testable import Setup

/// A Mac whose permissions the test sets, acting like the real one: refused or Settings-only permissions open
/// System Settings instead of a pop-up, and a closed Chrome or Messages can't say where it stands. It records what
/// setup asked of it, and keeps setup's memory, across "reopens" too, in memory only.
@MainActor
final class FakeMac {
    var claude = ClaudeCLI.Status.ready
    /// What the Mac has on record for Case.
    var states = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, PermissionState.off) })
    /// What the user picks in a pop-up: on to allow, refused to say no. None, or off for Chrome and Messages, is a
    /// pop-up that didn't get an answer.
    var answers: [Permission: PermissionState] = [:]
    var hasChrome = true
    /// Closed apps, which read as unknown.
    var closed: Set<Permission> = []
    var screenAtLaunch = false
    private(set) var asked: [Permission] = []
    private(set) var opened: [String] = []
    let memory = SetupMemory()

    /// Switched on in System Settings only: no pop-up asks for these.
    private static let settingsOnly: Set<Permission> = [.accessibility, .screenRecording, .fullDiskAccess]

    func allOn() {
        for permission in Permission.allCases { states[permission] = .on }
        screenAtLaunch = true
    }

    /// Everything before `permission` on.
    func on(before permission: Permission) {
        for earlier in Permission.allCases.prefix(while: { $0 != permission }) { states[earlier] = .on }
        screenAtLaunch = true
    }

    var system: SetupSystem {
        SetupSystem(
            claudeStatus: { self.claude },
            state: { self.closed.contains($0) ? .unknown : self.states[$0] ?? .off },
            ask: { self.ask($0) },
            isAvailable: { $0 != .chrome || self.hasChrome },
            screenAtLaunch: screenAtLaunch,
            installClaude: { self.opened.append("install") },
            openTerminal: { self.opened.append("terminal") },
            reopen: { self.opened.append("reopen") },
            memory: memory
        )
    }

    private func ask(_ permission: Permission) -> Asked {
        asked.append(permission)
        let before = states[permission] ?? .off
        if before != .on, Self.settingsOnly.contains(permission) || before == .refused {
            return Asked(before, inSettings: true)
        }
        if before == .off, let answer = answers[permission] { states[permission] = answer }
        return Asked(states[permission] ?? .off, inSettings: false)
    }

    /// A setup flow on this Mac after its first look, and what it showed last.
    func flow() async -> (SetupFlow, () -> Setup?) {
        let flow = SetupFlow(system: system)
        var shown: Setup?
        flow.show = { shown = $0 }
        await flow.tick()
        return (flow, { shown })
    }
}

extension SetupFlow {
    /// Presses the current row's button, and lets what it asked finish.
    func pressAndSettle(_ button: SetupButton = .primary) async {
        press(button)
        for _ in 0 ..< 50 where isAsking { await Task.yield() }
        await tick()
    }
}

import Brain
import Foundation
import Hands
import NotchUI
@testable import Setup

@MainActor
final class FakeMac {
    var claude = ClaudeCLI.Status.ready
    var states = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, PermissionState.off) })
    var answers: [Permission: PermissionState] = [:]
    var hasChrome = true
    var closed: Set<Permission> = []
    var screenAtLaunch = false
    private(set) var asked: [Permission] = []
    private(set) var opened: [String] = []
    let memory = SetupMemory()

    private static let settingsOnly: Set<Permission> = [.accessibility, .screenRecording, .fullDiskAccess]

    func allOn() {
        for permission in Permission.allCases { states[permission] = .on }
        screenAtLaunch = true
    }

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

    func flow() async -> (SetupFlow, () -> Setup?) {
        let flow = SetupFlow(system: system)
        var shown: Setup?
        flow.show = { shown = $0 }
        await flow.tick()
        return (flow, { shown })
    }
}

extension SetupFlow {
    func pressAndSettle(_ button: SetupButton = .primary) async {
        press(button)
        for _ in 0 ..< 50 where isAsking { await Task.yield() }
        await tick()
    }
}

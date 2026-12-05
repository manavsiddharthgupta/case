import Brain
import Hands
import NotchUI

public final class SetupFlow {
    enum Phase {
        case checking
        case ready(ticksLeft: Int)
        case done
    }

    public var show: (Setup?) -> Void = { _ in }

    private let system: SetupSystem
    private(set) var phase = Phase.checking
    private var claude: ClaudeCLI.Status?
    private var states: [Permission: PermissionState] = [:]
    private var waiting: Set<Permission> = []
    private(set) var isAsking = false
    private var wasShown = false
    private var ticks = 0
    private var running: Task<Void, Never>?

    static let readyTicks = 12
    private static let heldKey = "setup.heldQuestion"
    private static let automationKey = "setup.automationOn"

    public init(system: SetupSystem) {
        self.system = system
    }

    var permissions: [Permission] { Permission.allCases.filter(system.isAvailable) }

    var checklist: Checklist {
        Checklist(claude: claude, permissions: permissions, states: states, waiting: waiting, screenAtLaunch: system.screenAtLaunch)
    }

    public var isReady: Bool {
        claude == .ready && checklist.current == nil
    }

    // MARK: Running

    public func start() {
        guard running == nil else { return }
        running = Task {
            while !isDone {
                await tick()
                try? await Task.sleep(for: .seconds(1))
            }
            running = nil
        }
    }

    private var isDone: Bool {
        if case .done = phase { true } else { false }
    }

    func tick() async {
        switch phase {
        case .checking:
            await refresh()
            if isReady { phase = wasShown ? .ready(ticksLeft: Self.readyTicks) : .done }
        case .ready(let left):
            phase = left > 1 ? .ready(ticksLeft: left - 1) : .done
            if case .ready = phase { return }
        case .done: return
        }
        ticks += 1
        present()
    }

    private func refresh(all: Bool = false) async {
        if claude != .ready, claude == nil || ticks % 3 == 0 { claude = await system.claudeStatus() }
        guard !isAsking else { return }
        for permission in permissions where all || states[permission] != .on {
            var now = await system.state(permission)
            if permission.isAutomation { now = automation(now, for: permission) }
            states[permission] = now
            if now == .on { waiting.remove(permission) }
        }
    }

    public func recheck() {
        claude = nil
        phase = .checking
        start()
    }

    public func isStillReady() async -> Bool {
        guard isReady else { return false }
        await refresh(all: true)
        if isReady { return true }
        phase = .checking
        start()
        return false
    }

    public func postponeReady() {
        guard isReady else { return }
        phase = .done
        present()
    }

    public func announceReady() {
        guard isReady else { return }
        phase = .ready(ticksLeft: Self.readyTicks)
        present()
        start()
    }

    public func waitUntilReady() async {
        while !isReady { try? await Task.sleep(for: .milliseconds(300)) }
    }

    public func waitForAccessibility() async {
        while states[.accessibility] != .on { try? await Task.sleep(for: .milliseconds(300)) }
    }

    // MARK: Chrome and Messages

    private func automation(_ now: PermissionState, for permission: Permission) -> PermissionState {
        guard now == .unknown else {
            remember(now, for: permission)
            return now
        }
        if seenOn.contains(permission) { return .on }
        return states[permission] == .refused ? .refused : .off
    }

    private var seenOn: Set<Permission> {
        Set(system.memory.strings(Self.automationKey).compactMap(Permission.init))
    }

    private func remember(_ state: PermissionState, for permission: Permission) {
        var seen = seenOn
        switch state {
        case .on: seen.insert(permission)
        case .off, .refused: seen.remove(permission)
        case .unknown: return
        }
        system.memory.set(seen.map(\.rawValue).sorted(), for: Self.automationKey)
    }

    // MARK: Buttons

    public func press(_ button: SetupButton) {
        guard !isAsking else { return }
        if button == .reopen { return system.reopen() }
        switch phase {
        case .checking:
            switch checklist.current {
            case .claude: claude == .signedOut ? system.openTerminal() : system.installClaude()
            case .permission(let permission): act(on: permission)
            case nil: break
            }
        case .ready: phase = .done
        case .done: break
        }
        present()
    }

    private func act(on permission: Permission) {
        if permission == .screenRecording, states[permission] == .on { return system.reopen() }
        isAsking = true
        Task {
            let asked = await system.ask(permission)
            isAsking = false
            record(asked, for: permission)
            present()
        }
    }

    private func record(_ asked: Asked, for permission: Permission) {
        let now = permission.isAutomation ? automation(asked.state, for: permission) : asked.state
        states[permission] = now
        if asked.inSettings, now != .on { waiting.insert(permission) } else { waiting.remove(permission) }
    }

    // MARK: A question asked too early

    public func hold(_ question: String) -> Setup {
        system.memory.set(question, for: Self.heldKey)
        return .held(question: question, detail: checklist.heldDetail)
    }

    public func keep(_ question: String) {
        system.memory.set(question, for: Self.heldKey)
    }

    public func takeHeldQuestion() -> String? {
        defer { system.memory.set(nil, for: Self.heldKey) }
        return system.memory.string(Self.heldKey)
    }

    // MARK: Showing

    public func present() {
        switch phase {
        case .checking:
            wasShown = true
            show(.checklist(checklist.rows))
        case .ready: show(.ready)
        case .done: show(nil)
        }
    }

    public static func mode(showing setup: Setup?, over mode: NotchModel.Mode, isReady: Bool) -> NotchModel.Mode {
        switch mode {
        case .setup(.held) where !isReady: mode
        case .setup, .resting: setup.map(NotchModel.Mode.setup) ?? .resting
        default: mode
        }
    }
}

import Brain
import Hands
import NotchUI

/// Permission setup in the notch: Claude Code and every permission, one checklist, nothing skipped. Case answers
/// once all of it is on; a question asked before that is kept, even across a reopen, and answered then. Each
/// switch is noticed by itself where the Mac allows, checked about once a second.
public final class SetupFlow {
    enum Phase {
        /// Going through the checklist.
        case checking
        /// All on: "Case is ready" shows for a while, if setup was shown at all.
        case ready(ticksLeft: Int)
        case done
    }

    /// Shows what setup has to show, or nil once it has nothing.
    public var show: (Setup?) -> Void = { _ in }

    private let system: SetupSystem
    private(set) var phase = Phase.checking
    private var claude: ClaudeCLI.Status?
    private var states: [Permission: PermissionState] = [:]
    private var waiting: Set<Permission> = []
    /// While the Mac's own pop-up is up, or Case is asking an app: presses wait.
    private(set) var isAsking = false
    /// Setup showed this launch, so it says when Case is ready; a Case that needed nothing just starts.
    private var wasShown = false
    private var ticks = 0
    private var running: Task<Void, Never>?

    /// How long "Case is ready" stays, in ticks of about a second.
    static let readyTicks = 12
    private static let heldKey = "setup.heldQuestion"
    private static let automationKey = "setup.automationOn"

    public init(system: SetupSystem) {
        self.system = system
    }

    /// The permissions this Mac goes through: Chrome only once it's installed.
    var permissions: [Permission] { Permission.allCases.filter(system.isAvailable) }

    var checklist: Checklist {
        Checklist(claude: claude, permissions: permissions, states: states, waiting: waiting, screenAtLaunch: system.screenAtLaunch)
    }

    /// Case can answer: Claude Code and every permission are on and usable.
    public var isReady: Bool {
        claude == .ready && checklist.current == nil
    }

    // MARK: Running

    /// Checks about once a second until setup is done.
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

    /// One round: look at where things stand, move on if they're all on, and show it.
    func tick() async {
        switch phase {
        case .checking:
            await refresh()
            if isReady { phase = wasShown ? .ready(ticksLeft: Self.readyTicks) : .done }
        case .ready(let left):
            phase = left > 1 ? .ready(ticksLeft: left - 1) : .done
            // "Case is ready" shows once: dismissed early, it stays gone.
            if case .ready = phase { return }
        case .done: return
        }
        ticks += 1
        present()
    }

    /// Reads where things stand: the ones not on yet, or all of them.
    private func refresh(all: Bool = false) async {
        // Asking Claude Code runs a process, so not every second.
        if claude != .ready, claude == nil || ticks % 3 == 0 { claude = await system.claudeStatus() }
        guard !isAsking else { return }
        for permission in permissions where all || states[permission] != .on {
            var now = await system.state(permission)
            if permission.isAutomation { now = automation(now, for: permission) }
            states[permission] = now
            if now == .on { waiting.remove(permission) }
        }
    }

    /// Claude Code was removed or signed out since: back to the checklist.
    public func recheck() {
        claude = nil
        phase = .checking
        start()
    }

    /// Before an answer: a permission switched off since setup brings the checklist back, and the answer waits.
    public func isStillReady() async -> Bool {
        guard isReady else { return false }
        await refresh(all: true)
        if isReady { return true }
        phase = .checking
        start()
        return false
    }

    /// Onboarding comes next, so "Case is ready" waits for `announceReady()` instead of showing now.
    public func postponeReady() {
        guard isReady else { return }
        phase = .done
        present()
    }

    /// "Case is ready", with how to ask, once onboarding is over: shown however setup went this launch.
    public func announceReady() {
        guard isReady else { return }
        phase = .ready(ticksLeft: Self.readyTicks)
        present()
        start()
    }

    public func waitUntilReady() async {
        while !isReady { try? await Task.sleep(for: .milliseconds(300)) }
    }

    /// ⌥⌘ is only heard once Accessibility is on.
    public func waitForAccessibility() async {
        while states[.accessibility] != .on { try? await Task.sleep(for: .milliseconds(300)) }
    }

    // MARK: Chrome and Messages

    /// Chrome and Messages only say where they stand while they're open. Closed, a yes from before still counts,
    /// even from an earlier launch, and so does a no from earlier in this one.
    private func automation(_ now: PermissionState, for permission: Permission) -> PermissionState {
        guard now == .unknown else {
            remember(now, for: permission)
            return now
        }
        if seenOn.contains(permission) { return .on }
        return states[permission] == .refused ? .refused : .off
    }

    /// Chrome and Messages that said yes before, even in an earlier launch.
    private var seenOn: Set<Permission> {
        Set(system.memory.strings(Self.automationKey).compactMap(Permission.init))
    }

    /// Keeps a yes from Chrome or Messages, and forgets it once they say anything else while open.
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

    /// Where a permission stands after asking, and whether the user is off switching it on in System Settings.
    private func record(_ asked: Asked, for permission: Permission) {
        let now = permission.isAutomation ? automation(asked.state, for: permission) : asked.state
        states[permission] = now
        if asked.inSettings, now != .on { waiting.insert(permission) } else { waiting.remove(permission) }
    }

    // MARK: A question asked too early

    /// Keeps a question asked before setup is done, and says what it's waiting for.
    public func hold(_ question: String) -> Setup {
        system.memory.set(question, for: Self.heldKey)
        return .held(question: question, detail: checklist.heldDetail)
    }

    /// Keeps a question to answer once Case can, like one asked during onboarding, without showing anything.
    public func keep(_ question: String) {
        system.memory.set(question, for: Self.heldKey)
    }

    /// The question kept from before, once; it's forgotten as it's taken.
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

    /// What the notch shows once setup has `setup` to show, over `mode`. Setup never covers what the user is
    /// reading, and a question held until setup is done stays until the user goes back to setup or it's answered.
    public static func mode(showing setup: Setup?, over mode: NotchModel.Mode, isReady: Bool) -> NotchModel.Mode {
        switch mode {
        case .setup(.held) where !isReady: mode
        case .setup, .resting: setup.map(NotchModel.Mode.setup) ?? .resting
        default: mode
        }
    }
}

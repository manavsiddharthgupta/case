import Brain
import Hands
import NotchUI

/// What the checklist says: one row for Claude Code and one per permission, in the order they're done. The first
/// that isn't done is the one to act on; the rest wait their turn.
struct Checklist {
    var claude: ClaudeCLI.Status?
    var permissions: [Permission]
    var states: [Permission: PermissionState]
    /// Sent to System Settings for these, and waiting for the switch.
    var waiting: Set<Permission>
    var screenAtLaunch: Bool

    /// Done means Case can use it now: Screen Recording switched on after launch isn't, until Case reopens.
    func isDone(_ permission: Permission) -> Bool {
        states[permission] == .on && (permission != .screenRecording || screenAtLaunch)
    }

    var isClaudeDone: Bool { claude == .ready || claude == nil }

    /// What the user acts on next: Claude Code, or a permission.
    enum Item: Equatable {
        case claude
        case permission(Permission)
    }

    var current: Item? {
        if !isClaudeDone { return .claude }
        return permissions.first { !isDone($0) }.map(Item.permission)
    }

    var rows: [SetupRow] {
        let current = current
        return [claudeRow(isCurrent: current == .claude)] + permissions.map { row(for: $0, isCurrent: current == .permission($0)) }
    }

    // MARK: Rows

    private func claudeRow(isCurrent: Bool) -> SetupRow {
        switch claude {
        case .notInstalled:
            SetupRow(id: "claude", title: "Claude Code", why: "Install it, then Case connects by itself",
                     state: isCurrent ? .current(action: "Install") : .later)
        case .signedOut:
            SetupRow(id: "claude", title: "Sign in to Claude Code", why: "Run claude auth login in Terminal",
                     state: isCurrent ? .current(action: "Open Terminal") : .later)
        case .ready, nil:
            SetupRow(id: "claude", title: "Claude Code", why: "Case answers with your own Claude Code", state: .done("Ready"))
        }
    }

    private func row(for permission: Permission, isCurrent: Bool) -> SetupRow {
        let id = permission.rawValue, title = permission.name
        if isDone(permission) { return SetupRow(id: id, title: title, why: Self.why(permission), state: .done("On")) }
        guard isCurrent else { return SetupRow(id: id, title: title, why: Self.why(permission), state: .later) }
        if permission == .screenRecording, states[permission] == .on {
            return SetupRow(id: id, title: title, why: "It's on. Reopen Case to start using it", state: .current(action: "Reopen"))
        }
        if waiting.contains(permission) { return waitingRow(for: permission) }
        if states[permission] == .refused {
            return SetupRow(id: id, title: title, why: "Said no before. Switch on Case there", state: .current(action: "Open Settings"))
        }
        let action = permission == .fullDiskAccess ? "Open Settings" : "Allow"
        return SetupRow(id: id, title: title, why: Self.why(permission), state: .current(action: action))
    }

    /// While the user is in System Settings: where to look, and a way back there.
    private func waitingRow(for permission: Permission) -> SetupRow {
        let id = permission.rawValue, name = permission.name
        switch permission {
        case .screenRecording:
            // The Mac only says it's on once Case restarts, so Reopen is the way on.
            return SetupRow(id: id, title: "Switch on Case in Screen Recording", why: "Privacy & Security, then press Reopen",
                            state: .waiting(action: "Reopen", sends: .reopen, isWatched: false))
        case .chrome, .messages:
            // Whether Case may control an app is only known while it's open, so the user says when to look again.
            return SetupRow(id: id, title: "Switch on \(name) under Case", why: "Privacy & Security › Automation",
                            state: .waiting(action: "Check again", sends: .primary, isWatched: false))
        default:
            return SetupRow(id: id, title: "Switch on Case in \(name)", why: "Privacy & Security › \(name)",
                            state: .waiting(action: "Open Settings", sends: .primary, isWatched: true))
        }
    }

    static func why(_ permission: Permission) -> String {
        switch permission {
        case .accessibility: "So ⌥⌘ works, and Case can click and type"
        case .screenRecording: "So Case can see the window it's working in"
        case .fullDiskAccess: "So Case can reach files and Messages"
        case .microphone: "So you can hold ⌥⌘ and just talk"
        case .contacts: "So Case shows names, not phone numbers"
        case .reminders: "So reminders reach your iPhone and Watch"
        case .chrome: "So Case can find, switch and close your tabs"
        case .messages: "So Case can send an iMessage when you ask"
        }
    }

    // MARK: A question asked too early

    /// Why a question is waiting, for the first thing that isn't done.
    var heldDetail: String {
        switch current {
        case .claude: return "Case needs Claude Code to answer. It'll answer this once it's set up."
        case .permission(.screenRecording) where states[.screenRecording] == .on:
            return "Reopen Case so it can see your windows. It'll answer this then."
        case .permission(.screenRecording): return "Case needs Screen Recording to see your windows. It'll answer this once it's on."
        case .permission(let permission): return "Case needs \(permission.name) first. It'll answer this once setup is done."
        case nil: return "It'll answer this in a moment."
        }
    }
}

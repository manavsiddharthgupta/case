import AppKit
import ApplicationServices
import AVFoundation
import Contacts
import CoreGraphics
import EventKit
import Synchronization

/// What Case asks the Mac for, in the order setup asks. Claude Code isn't one of these: `ClaudeCLI` checks it.
public enum Permission: String, CaseIterable, Sendable {
    case accessibility, screenRecording, fullDiskAccess, microphone, contacts, reminders, chrome, messages

    /// Controlling another app, asked per app: Chrome, Messages.
    public var isAutomation: Bool { self == .chrome || self == .messages }

    /// What it's called in System Settings.
    public var name: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        case .fullDiskAccess: "Full Disk Access"
        case .microphone: "Microphone"
        case .contacts: "Contacts"
        case .reminders: "Reminders"
        case .chrome: "Chrome"
        case .messages: "Messages"
        }
    }
}

/// Where a permission stands.
public enum PermissionState: Sendable, Equatable {
    case on
    /// Not on yet: a pop-up can still ask, or System Settings is where it's switched on.
    case off
    /// A pop-up said no before, so the Mac won't ask again: only System Settings can turn it on.
    case refused
    /// Can't tell right now: Chrome or Messages is closed, and the Mac only says while it's open.
    case unknown
}

/// What asking for a permission did.
public struct Asked: Sendable, Equatable {
    public var state: PermissionState
    /// System Settings opened, for the user to switch it on there: no pop-up could ask.
    public var inSettings: Bool

    public init(_ state: PermissionState, inSettings: Bool) {
        self.state = state
        self.inSettings = inSettings
    }
}

public enum Permissions {
    /// Checked without asking: nothing here shows a pop-up.
    @concurrent
    public static func state(of permission: Permission) async -> PermissionState {
        switch permission {
        case .accessibility: return AXIsProcessTrusted() ? .on : .off
        case .screenRecording: return CGPreflightScreenCaptureAccess() ? .on : .off
        case .fullDiskAccess: return hasFullDiskAccess() ? .on : .off
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .on
            case .notDetermined: return .off
            default: return .refused
            }
        case .contacts:
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized, .limited: return .on
            case .notDetermined: return .off
            default: return .refused
            }
        case .reminders:
            switch EKEventStore.authorizationStatus(for: .reminder) {
            case .fullAccess: return .on
            case .notDetermined: return .off
            default: return .refused
            }
        case .chrome, .messages: return automationState(of: permission)
        }
    }

    /// Whether Case could use it here at all: Chrome only once it's installed.
    public static func isAvailable(_ permission: Permission) -> Bool {
        guard let app = app(for: permission) else { return true }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil
    }

    /// Asks for it the way the Mac allows: the Mac's own pop-up where it can still show one, and System Settings
    /// otherwise. Returns once the pop-up is answered, with where it stands then; for System Settings, at once.
    @concurrent @discardableResult
    public static func ask(_ permission: Permission) async -> Asked {
        switch permission {
        case .accessibility:
            // The first time, the Mac's own alert puts Case in the list. Settings opens either way, so a dismissed
            // alert doesn't leave the user with nowhere to switch it on.
            if !askedOnce(permission) {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            return await inSettings(permission)
        case .screenRecording:
            if !askedOnce(permission) { CGRequestScreenCaptureAccess() }
            return await inSettings(permission)
        case .fullDiskAccess:
            return await inSettings(permission)
        case .microphone, .contacts, .reminders:
            // Once answered, the Mac doesn't ask again.
            guard await state(of: permission) == .off else { return await inSettings(permission) }
            switch permission {
            case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
            case .contacts: _ = try? await CNContactStore().requestAccess(for: .contacts)
            default: _ = try? await EKEventStore().requestFullAccessToReminders()
            }
            return await Asked(state(of: permission), inSettings: false)
        case .chrome, .messages:
            return await askToAutomate(permission)
        }
    }

    private static func inSettings(_ permission: Permission) async -> Asked {
        await openSettings(for: permission)
        return await Asked(state(of: permission), inSettings: true)
    }

    /// The page in System Settings where Case is switched on.
    @MainActor
    public static func openSettings(for permission: Permission) {
        let page = switch permission {
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        case .fullDiskAccess: "Privacy_AllFiles"
        case .microphone: "Privacy_Microphone"
        case .contacts: "Privacy_Contacts"
        case .reminders: "Privacy_Reminders"
        case .chrome, .messages: "Privacy_Automation"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
    }

    // MARK: Checks

    /// Messages' database is what Full Disk Access is for. Without Messages ever used, the Mac's own privacy
    /// database stands in: both are only readable with it.
    private static func hasFullDiskAccess() -> Bool {
        if (try? MessagesDatabase()) != nil { return true }
        let privacy = URL.homeDirectory.appending(path: "Library/Application Support/com.apple.TCC/TCC.db")
        return (try? FileHandle(forReadingFrom: privacy))?.closeFile() != nil
    }

    private static func app(for permission: Permission) -> String? {
        switch permission {
        case .chrome: Chrome.bundleID
        case .messages: "com.apple.MobileSMS"
        default: nil
        }
    }

    /// Controlling an app is only known while it's open.
    private static func automationState(of permission: Permission) -> PermissionState {
        guard let bundleID = app(for: permission) else { return .off }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { return .unknown }
        var target = NSAppleEventDescriptor(bundleIdentifier: bundleID).aeDesc!.pointee
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false) {
        case noErr: return .on
        case OSStatus(errAEEventNotPermitted): return .refused
        case OSStatus(errAEEventWouldRequireUserConsent): return .off
        // Anything else, like the app quitting or still starting, says nothing about the permission.
        default: return .unknown
        }
    }

    /// Asked the way the tools reach the app, through osascript, so it's the same permission they use. The app has
    /// to be open to be asked, and to tell where it stands; one Case opened for this is closed again. Turned down
    /// before, no pop-up can show, so System Settings opens instead.
    private static func askToAutomate(_ permission: Permission) async -> Asked {
        guard let bundleID = app(for: permission),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return Asked(.off, inSettings: false) }
        let wasOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        if !wasOpen {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
        defer { if !wasOpen { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.terminate() } } }
        switch automationState(of: permission) {
        case .on: return Asked(.on, inSettings: false)
        case .refused:
            await openSettings(for: permission)
            return Asked(.refused, inSettings: true)
        case .off, .unknown:
            let name = permission == .chrome ? "Google Chrome" : "Messages"
            do {
                _ = try await AppleScript.run("Application(\"\(name)\").windows.length", app: name)
                return Asked(.on, inSettings: false)
            } catch {
                // A no in the pop-up just now reads as refused. Anything else, like the app still starting or a
                // pop-up left too long, isn't a no: it stays to ask again.
                let now = automationState(of: permission)
                return Asked(now == .refused ? .refused : .off, inSettings: false)
            }
        }
    }

    private static let asked = Mutex<Set<Permission>>([])

    /// True after the first time in this run.
    private static func askedOnce(_ permission: Permission) -> Bool {
        asked.withLock { !$0.insert(permission).inserted }
    }
}

import AppKit
import ApplicationServices
import AVFoundation
import Contacts
import CoreGraphics
import EventKit
import Synchronization

public enum Permission: String, CaseIterable, Sendable {
    case accessibility, screenRecording, fullDiskAccess, microphone, contacts, reminders, chrome, messages

    public var isAutomation: Bool { self == .chrome || self == .messages }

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

public enum PermissionState: Sendable, Equatable {
    case on
    case off
    case refused
    case unknown
}

public struct Asked: Sendable, Equatable {
    public var state: PermissionState
    public var inSettings: Bool

    public init(_ state: PermissionState, inSettings: Bool) {
        self.state = state
        self.inSettings = inSettings
    }
}

public enum Permissions {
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

    public static func isAvailable(_ permission: Permission) -> Bool {
        guard let app = app(for: permission) else { return true }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil
    }

    @concurrent @discardableResult
    public static func ask(_ permission: Permission) async -> Asked {
        switch permission {
        case .accessibility:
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

    private static func automationState(of permission: Permission) -> PermissionState {
        guard let bundleID = app(for: permission) else { return .off }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { return .unknown }
        var target = NSAppleEventDescriptor(bundleIdentifier: bundleID).aeDesc!.pointee
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false) {
        case noErr: return .on
        case OSStatus(errAEEventNotPermitted): return .refused
        case OSStatus(errAEEventWouldRequireUserConsent): return .off
        default: return .unknown
        }
    }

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
                let now = automationState(of: permission)
                return Asked(now == .refused ? .refused : .off, inSettings: false)
            }
        }
    }

    private static let asked = Mutex<Set<Permission>>([])

    private static func askedOnce(_ permission: Permission) -> Bool {
        asked.withLock { !$0.insert(permission).inserted }
    }
}

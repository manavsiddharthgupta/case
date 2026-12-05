import AppKit
import ApplicationServices
import Synchronization

extension Control {
    public struct CantBringForward: LocalizedError {
        let app: String
        public var errorDescription: String? { "Case couldn't bring \(app) to the front." }
    }

    struct Trip: Sendable {
        var from: pid_t?
        var brought: Set<pid_t> = []
        var userClicked = false
    }

    private static let trip = Mutex<Trip?>(nil)
    @MainActor private static var clickWatch: Any?

    private static let userPause = 1.0
    private static let typing: [CGEventType] = [.keyDown]
    private static let typingAndPointing = typing + [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel]
    private static let longestWait = Duration.seconds(3)

    static func bringForward(_ app: NSRunningApplication) async throws {
        guard await frontmost() != app.processIdentifier else { return }
        try await waitForUserPause(pointing: false)
        let from = await frontmost()
        trip.withLock { trip in
            var current = trip ?? Trip(from: from == ProcessInfo.processInfo.processIdentifier ? nil : from)
            current.brought.insert(app.processIdentifier)
            trip = current
        }
        await watchClicks()
        let activated = await activate(app)
        unminimize(app)
        guard activated, await windowShowing(app) else {
            throw CantBringForward(app: app.localizedName ?? "the app")
        }
        try await Task.sleep(for: .milliseconds(400))
    }

    public static func switchBack() async {
        guard let trip = trip.withLock({ trip in defer { trip = nil }; return trip }) else { return }
        await MainActor.run {
            if let clickWatch { NSEvent.removeMonitor(clickWatch) }
            clickWatch = nil
        }
        guard shouldSwitchBack(trip, front: await frontmost()), let from = trip.from,
              let app = NSRunningApplication(processIdentifier: from), !app.isTerminated
        else { return }
        _ = await activate(app)
    }

    static func shouldSwitchBack(_ trip: Trip, front: pid_t?) -> Bool {
        guard trip.from != nil, let front, !trip.userClicked else { return false }
        return trip.brought.contains(front)
    }

    private static func watchClicks() async {
        await MainActor.run {
            guard clickWatch == nil else { return }
            clickWatch = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != ownEventTag else { return }
                trip.withLock { $0?.userClicked = true }
            }
        }
    }

    // MARK: Helpers

    static func isFront(_ app: NSRunningApplication) async -> Bool {
        await frontmost() == app.processIdentifier
    }

    private static func frontmost() async -> pid_t? {
        await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    }

    private static func activate(_ app: NSRunningApplication) async -> Bool {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if await waitUntil({ await isFront(app) }) { return true }
        _ = await MainActor.run { app.activate() }
        return await waitUntil { await isFront(app) }
    }

    private static func unminimize(_ app: NSRunningApplication) {
        let windows: [AXUIElement] = Accessibility.value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
        guard let first = windows.first, windows.allSatisfy({ Accessibility.value($0, kAXMinimizedAttribute) == true }) else { return }
        AXUIElementSetAttributeValue(first, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    private static func windowShowing(_ app: NSRunningApplication) async -> Bool {
        await waitUntil {
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return windows.contains { window in
                (window[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && (window[kCGWindowLayer as String] as? Int) == 0
            }
        }
    }

    private static func waitUntil(_ done: () async -> Bool) async -> Bool {
        for _ in 0 ..< 30 {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    static func waitForUserPause(pointing: Bool) async throws {
        let start = ContinuousClock.now
        let watched = pointing ? typingAndPointing : typing
        func isBusy() -> Bool {
            watched.contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < userPause }
        }
        while isBusy(), ContinuousClock.now - start < longestWait {
            try checkNotStopped()
            try await Task.sleep(for: .milliseconds(100))
        }
        try checkNotStopped()
    }
}

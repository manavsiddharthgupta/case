import AppKit
import ApplicationServices
import Synchronization

/// Bringing an app to the front for what can't be done behind other apps, and taking the user back afterwards.
/// Clicks, filling Mac apps' fields, their scroll bars and menus work behind. Web pages are different: they ignore
/// keys while their app is behind, Chrome dims its menus, and a page in an app on another Space, like a full-screen
/// one, isn't drawn at all. The picture after each step needs a window drawn, so Chrome-like apps come forward at a
/// task's first step.
extension Control {
    public struct CantBringForward: LocalizedError {
        let app: String
        public var errorDescription: String? { "Case couldn't bring \(app) to the front." }
    }

    /// One task's trip away from the user's app: where they were, and the apps Case brought forward since.
    struct Trip: Sendable {
        /// The app the user was in. Nil when it was Case itself.
        var from: pid_t?
        var brought: Set<pid_t> = []
        /// The user clicked somewhere other than Case since, as in the app Case brought forward.
        var userClicked = false
    }

    private static let trip = Mutex<Trip?>(nil)
    /// Watches the user's clicks during a trip. Clicks on Case itself, like Allow, never reach it.
    @MainActor private static var clickWatch: Any?

    /// A pause this long in the user's typing or pointing, in seconds, means they aren't halfway through something.
    private static let userPause = 1.0
    /// What counts as the user busy: typing, and for the pointer, also moving, clicking, dragging and scrolling.
    private static let typing: [CGEventType] = [.keyDown]
    private static let typingAndPointing = typing + [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel]
    /// After this long, Case goes ahead even if the user is still typing.
    private static let longestWait = Duration.seconds(3)

    /// Brings `app` to the front with its window showing. Waits first for the user to pause their typing, so
    /// their keys don't land in it. `switchBack` takes them back when the task ends.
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
        // Switching Spaces slides for a moment, and apps redraw and update their menus once they're in front.
        try await Task.sleep(for: .milliseconds(400))
    }

    /// At the end of a task: takes the user back to the app they were in, unless they've moved on themselves,
    /// to another app or by clicking in the one Case brought forward.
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

    /// A click in another app's window means the user is using it: it's theirs now. Case's own pointer clicks
    /// don't count.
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

    /// Whether the app is the one in front. Asked on the main thread, where it's up to date.
    static func isFront(_ app: NSRunningApplication) async -> Bool {
        await frontmost() == app.processIdentifier
    }

    private static func frontmost() async -> pid_t? {
        await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    }

    /// Through Accessibility, which works from the background; the usual way needs the asking app to be in front.
    private static func activate(_ app: NSRunningApplication) async -> Bool {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if await waitUntil({ await isFront(app) }) { return true }
        _ = await MainActor.run { app.activate() }
        return await waitUntil { await isFront(app) }
    }

    /// A window minimized to the Dock stays there when its app comes forward, so it's brought back when it's the
    /// only kind the app has.
    private static func unminimize(_ app: NSRunningApplication) {
        let windows: [AXUIElement] = Accessibility.value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
        guard let first = windows.first, windows.allSatisfy({ Accessibility.value($0, kAXMinimizedAttribute) == true }) else { return }
        AXUIElementSetAttributeValue(first, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    /// One of the app's windows is on the screen, as it is once a switch of Spaces has happened.
    private static func windowShowing(_ app: NSRunningApplication) async -> Bool {
        await waitUntil {
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return windows.contains { window in
                (window[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && (window[kCGWindowLayer as String] as? Int) == 0
            }
        }
    }

    /// Checks every 50 ms, for up to 1.5 s.
    private static func waitUntil(_ done: () async -> Bool) async -> Bool {
        for _ in 0 ..< 30 {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// Waits until the user has stopped typing for a moment, and with `pointing`, moving the pointer, clicking and
    /// scrolling too.
    static func waitForUserPause(pointing: Bool) async throws {
        let start = ContinuousClock.now
        // Only the user's own keyboard and mouse count, not the events Case makes.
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

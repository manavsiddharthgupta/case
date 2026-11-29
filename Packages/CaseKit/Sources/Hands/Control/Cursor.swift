import AppKit
import ApplicationServices
import Synchronization

/// Case's own cursor, shown where it acts so the user can follow along; the user's pointer stays theirs. Hands only
/// says where it goes; the app draws it.
extension Control {
    public enum CursorMove: Sendable, Equatable {
        /// To this point on the screen, in points from the top-left of the main screen.
        case to(CGPoint)
        /// The task is over, the user stopped it or went to another app, or Case has paused between steps.
        case away
    }

    /// Where the moves go: the one cursor the app shows. None in tests, so actions don't wait for a glide.
    private static let cursorListener = Mutex<Listener?>(nil)
    private struct Listener {
        let id = UUID()
        let moves: AsyncStream<CursorMove>.Continuation
    }

    /// The app the cursor is over and the move that put it there, while it shows.
    private struct Showing {
        let app: pid_t
        let move = UUID()
    }

    private static let showing = Mutex<Showing?>(nil)

    /// How long the cursor takes to glide to a spot, so it gets there before the action does.
    public static let cursorGlide = Duration.milliseconds(250)
    /// With no new step for this long, Claude is thinking or writing its answer, and the cursor goes.
    static let cursorIdle = Duration.seconds(3)

    /// The cursor's moves, for the app to draw. A new listener replaces the last; once one stops listening,
    /// actions stop waiting for the cursor.
    public static func cursorMoves() -> AsyncStream<CursorMove> {
        let (moves, continuation) = AsyncStream.makeStream(of: CursorMove.self, bufferingPolicy: .bufferingNewest(1))
        let listener = Listener(moves: continuation)
        continuation.onTermination = { _ in
            cursorListener.withLock { if $0?.id == listener.id { $0 = nil } }
        }
        let replaced = cursorListener.withLock { current in defer { current = listener }; return current }
        replaced?.moves.finish()
        _ = frontAppWatch
        return moves
    }

    /// Moves the cursor to the middle of a control, then waits for it to get there.
    static func pointCursor(at element: AXUIElement) async throws {
        let frame = Accessibility.attributes(of: element).frame
        guard !frame.isNull, !isOutOfView(frame) else { return }
        var app: pid_t = 0
        AXUIElementGetPid(element, &app)
        try await pointCursor(at: CGPoint(x: frame.midX, y: frame.midY), in: app)
    }

    /// Keys have no spot of their own, so the cursor goes to what has focus: a field, or something small. A whole
    /// page or list has focus too, and its middle would point at nothing in particular.
    static func pointCursor(atFocusIn app: NSRunningApplication) async throws {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = Accessibility.value(root, kAXFocusedUIElementAttribute) else { return }
        try await pointCursor(atFocused: focused, Accessibility.attributes(of: focused), in: app)
    }

    /// The same, for a focused element already looked up.
    static func pointCursor(atFocused focused: AXUIElement, _ info: Accessibility.Attributes, in app: NSRunningApplication) async throws {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window: AXUIElement = Accessibility.value(root, kAXFocusedWindowAttribute) else { return }
        let takesText = kind(ofRole: info.role, subrole: info.subrole)?.takesText == true
        guard takesText || isSmallPart(info.frame, of: Accessibility.attributes(of: window).frame) else { return }
        try await pointCursor(at: focused)
    }

    /// Moves the cursor to a point, then waits for it to get there. Only when that app shows there: a cursor over
    /// another app's window would point at the wrong thing. Esc before it gets there stops the action it was
    /// showing, since that's when the user sees where Case is about to act.
    static func pointCursor(at point: CGPoint, in app: pid_t) async throws {
        try checkNotStopped()
        guard isCursorShown, let found = hit(at: point) else { return }
        var owner: pid_t = 0
        guard AXUIElementGetPid(found, &owner) == .success, owner == app else { return }
        showCursor(at: point, over: app)
        try? await Task.sleep(for: cursorGlide)
        do {
            try checkNotStopped()
        } catch {
            // Esc may have come between the check and the move, and found nothing to hide yet.
            hideCursor()
            throw error
        }
    }

    /// Shows the cursor at a point over an app's window, and hides it again if no other step follows in time.
    static func showCursor(at point: CGPoint, over app: pid_t, idle: Duration = cursorIdle) {
        let shown = Showing(app: app)
        // Changed and sent under one lock, so a hide for an older move can never land after a newer one.
        showing.withLock { current in
            current = shown
            send(.to(point))
        }
        Task {
            try? await Task.sleep(for: idle)
            hideCursor(if: { $0.move == shown.move })
        }
    }

    /// At the end of a task and on Esc. Sent even when nothing seems to show, so the cursor can't be left behind.
    public static func hideCursor() {
        showing.withLock { current in
            current = nil
            send(.away)
        }
    }

    /// Hides the cursor when it shows and fits the condition.
    private static func hideCursor(if fits: (Showing) -> Bool) {
        showing.withLock { current in
            guard let shown = current, fits(shown) else { return }
            current = nil
            send(.away)
        }
    }

    /// The user going to another app means the cursor would sit over that one, pointing at nothing of Case's.
    /// Set up once, by the first listener.
    private static let frontAppWatch: Void = {
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                              queue: nil) { note in
            let front = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            hideCursor(if: { $0.app != front })
        }
    }()

    static var isCursorShown: Bool {
        cursorListener.withLock { $0 != nil }
    }

    /// A part of a window small enough to be one thing in it, like a button or a field, rather than a canvas, a list
    /// or the page itself.
    static func isSmallPart(_ frame: CGRect, of window: CGRect) -> Bool {
        frame.width * frame.height <= window.width * window.height / 20
    }

    /// A part that covers most of its window, like the page itself, rather than a list or a panel in it.
    static func isMostOf(_ window: CGRect, _ frame: CGRect) -> Bool {
        frame.width * frame.height >= window.width * window.height / 2
    }

    private static func send(_ move: CursorMove) {
        cursorListener.withLock { _ = $0?.moves.yield(move) }
    }
}

import AppKit
import ApplicationServices
import Synchronization

extension Control {
    public enum CursorMove: Sendable, Equatable {
        case to(CGPoint)
        case away
    }

    private static let cursorListener = Mutex<Listener?>(nil)
    private struct Listener {
        let id = UUID()
        let moves: AsyncStream<CursorMove>.Continuation
    }

    private struct Showing {
        let app: pid_t
        let move = UUID()
    }

    private static let showing = Mutex<Showing?>(nil)

    public static let cursorGlide = Duration.milliseconds(250)
    static let cursorIdle = Duration.seconds(3)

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

    static func pointCursor(at element: AXUIElement) async throws {
        let frame = Accessibility.attributes(of: element).frame
        guard !frame.isNull, !isOutOfView(frame) else { return }
        var app: pid_t = 0
        AXUIElementGetPid(element, &app)
        try await pointCursor(at: CGPoint(x: frame.midX, y: frame.midY), in: app)
    }

    static func pointCursor(atFocusIn app: NSRunningApplication) async throws {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = Accessibility.value(root, kAXFocusedUIElementAttribute) else { return }
        try await pointCursor(atFocused: focused, Accessibility.attributes(of: focused), in: app)
    }

    static func pointCursor(atFocused focused: AXUIElement, _ info: Accessibility.Attributes, in app: NSRunningApplication) async throws {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window: AXUIElement = Accessibility.value(root, kAXFocusedWindowAttribute) else { return }
        let takesText = kind(ofRole: info.role, subrole: info.subrole)?.takesText == true
        guard takesText || isSmallPart(info.frame, of: Accessibility.attributes(of: window).frame) else { return }
        try await pointCursor(at: focused)
    }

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
            hideCursor()
            throw error
        }
    }

    static func showCursor(at point: CGPoint, over app: pid_t, idle: Duration = cursorIdle) {
        let shown = Showing(app: app)
        showing.withLock { current in
            current = shown
            send(.to(point))
        }
        Task {
            try? await Task.sleep(for: idle)
            hideCursor(if: { $0.move == shown.move })
        }
    }

    public static func hideCursor() {
        showing.withLock { current in
            current = nil
            send(.away)
        }
    }

    private static func hideCursor(if fits: (Showing) -> Bool) {
        showing.withLock { current in
            guard let shown = current, fits(shown) else { return }
            current = nil
            send(.away)
        }
    }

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

    static func isSmallPart(_ frame: CGRect, of window: CGRect) -> Bool {
        frame.width * frame.height <= window.width * window.height / 20
    }

    static func isMostOf(_ window: CGRect, _ frame: CGRect) -> Bool {
        frame.width * frame.height >= window.width * window.height / 2
    }

    private static func send(_ move: CursorMove) {
        cursorListener.withLock { _ = $0?.moves.yield(move) }
    }
}

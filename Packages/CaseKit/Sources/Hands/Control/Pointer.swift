import AppKit
import CoreGraphics

/// The user's real pointer, borrowed for a moment when nothing else can reach a spot: it clicks or scrolls there,
/// then goes straight back to where it was. Only after the user pauses, only with the app in front, and only when the
/// spot reaches that window, never Case or another window over it.
extension Control {
    /// Marks the pointer events Case makes ("CASE" in ASCII), so watching for the user's own clicks can tell them
    /// apart.
    static let ownEventTag: Int64 = 0x4341_5345

    /// Clicks at a point in the window with the pointer, and puts the pointer back.
    static func pointerClick(at point: CGPoint, in app: NSRunningApplication, window: AXUIElement) async throws {
        try await usePointer(at: point, in: app, window: window, gap: .milliseconds(30)) { source in
            [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp].map {
                CGEvent(mouseEventSource: source, mouseType: $0, mouseCursorPosition: point, mouseButton: .left)
            }
        }
    }

    /// Turns the scroll wheel with the pointer at a point in the window, about `distance` points in steps, the way
    /// a hand would, and puts the pointer back.
    static func pointerScroll(_ direction: ScrollDirection, by distance: Double, at point: CGPoint, in app: NSRunningApplication,
                              window: AXUIElement) async throws {
        try await usePointer(at: point, in: app, window: window, gap: .milliseconds(16)) { source in
            let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
            let turns = wheelTurns(direction, by: distance).map { amount in
                let turn = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0)
                turn?.location = point
                return turn
            }
            return [move] + turns
        }
        // Pages and lists glide on for a moment after the wheel stops.
        try await Task.sleep(for: .milliseconds(400))
    }

    /// The wheel's steps, in points: up is positive. Ten steps, so apps that ignore one big jump still follow.
    static func wheelTurns(_ direction: ScrollDirection, by distance: Double) -> [Int32] {
        let steps = 10
        let step = Int32((distance / Double(steps)).rounded())
        return Array(repeating: direction == .up || direction == .top ? step : -step, count: steps)
    }

    /// Sends Case's own pointer events at a point, then puts the pointer back. All are made before any is sent, so
    /// a press is never left without its release.
    private static func usePointer(at point: CGPoint, in app: NSRunningApplication, window: AXUIElement, gap: Duration,
                                   events make: (CGEventSource?) -> [CGEvent?]) async throws {
        try await waitForUserPause(pointing: true)
        try await bringForward(app)
        try checkNotStopped()
        guard element(at: point, inside: window) != nil else { throw SpotError.covered(app.localizedName ?? "the app") }
        // Events of Case's own, so they don't count as the user's last move or click.
        let made = make(CGEventSource(stateID: .privateState))
        let events = made.compactMap(\.self)
        guard events.count == made.count, let start = CGEvent(source: nil)?.location else { throw ScreenError.cantClick("That spot") }
        for event in events {
            event.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
            event.post(tap: .cghidEventTap)
            // Not cut short by a cancelled task, so a release always follows its press.
            try? await Task.sleep(for: gap)
        }
        putPointer(at: start)
    }

    private static func putPointer(at point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        // A warp stops the mouse from moving the pointer for a moment unless they're joined again.
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

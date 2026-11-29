import AppKit
import CoreGraphics

/// The user's real pointer, borrowed for a moment when nothing else can reach a spot: it clicks there, then goes
/// straight back to where it was. Only after the user pauses, only with the app in front, and only when a click
/// there reaches that window, never Case or another window over it.
extension Control {
    /// Marks the pointer events Case makes ("CASE" in ASCII), so watching for the user's own clicks can tell them
    /// apart.
    static let ownEventTag: Int64 = 0x4341_5345

    /// Clicks at a point in the window with the pointer, and puts the pointer back.
    static func pointerClick(at point: CGPoint, in app: NSRunningApplication, window: AXUIElement) async throws {
        try await waitForUserPause(pointing: true)
        try await bringForward(app)
        try checkNotStopped()
        guard element(at: point, inside: window) != nil else { throw SpotError.covered(app.localizedName ?? "the app") }
        // Events of Case's own, so they don't count as the user's last move or click. All are made before any is
        // sent, so the button is never left held down.
        let source = CGEventSource(stateID: .privateState)
        let events = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp].compactMap {
            CGEvent(mouseEventSource: source, mouseType: $0, mouseCursorPosition: point, mouseButton: .left)
        }
        guard events.count == 3, let start = CGEvent(source: nil)?.location else { throw ScreenError.cantClick("That spot") }
        for event in events {
            event.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
            event.post(tap: .cghidEventTap)
            // Not cut short by a cancelled task, so the release always follows the press.
            try? await Task.sleep(for: .milliseconds(30))
        }
        putPointer(at: start)
    }

    private static func putPointer(at point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        // A warp stops the mouse from moving the pointer for a moment unless they're joined again.
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

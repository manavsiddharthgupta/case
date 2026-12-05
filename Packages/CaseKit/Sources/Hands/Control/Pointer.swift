import AppKit
import CoreGraphics

extension Control {
    static let ownEventTag: Int64 = 0x4341_5345

    static func pointerClick(at point: CGPoint, in app: NSRunningApplication, window: AXUIElement) async throws {
        try await usePointer(at: point, in: app, window: window, gap: .milliseconds(30)) { source in
            [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp].map {
                CGEvent(mouseEventSource: source, mouseType: $0, mouseCursorPosition: point, mouseButton: .left)
            }
        }
    }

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
        try await Task.sleep(for: .milliseconds(400))
    }

    static func wheelTurns(_ direction: ScrollDirection, by distance: Double) -> [Int32] {
        let steps = 10
        let step = Int32((distance / Double(steps)).rounded())
        return Array(repeating: direction == .up || direction == .top ? step : -step, count: steps)
    }

    private static func usePointer(at point: CGPoint, in app: NSRunningApplication, window: AXUIElement, gap: Duration,
                                   events make: (CGEventSource?) -> [CGEvent?]) async throws {
        try await waitForUserPause(pointing: true)
        try await bringForward(app)
        try checkNotStopped()
        guard element(at: point, inside: window) != nil else { throw SpotError.covered(app.localizedName ?? "the app") }
        let made = make(CGEventSource(stateID: .privateState))
        let events = made.compactMap(\.self)
        guard events.count == made.count, let start = CGEvent(source: nil)?.location else { throw ScreenError.cantClick("That spot") }
        for event in events {
            event.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
            event.post(tap: .cghidEventTap)
            try? await Task.sleep(for: gap)
        }
        putPointer(at: start)
    }

    private static func putPointer(at point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

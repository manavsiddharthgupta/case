import AppKit
import ApplicationServices
import Synchronization

/// Clicking at a spot in the latest picture, for what has no number: a chat in WhatsApp, a cell in a canvas.
/// Accessibility is asked what's there first, and a real control is pressed without touching the pointer. When
/// Accessibility finds no control there, the user's pointer clicks it and is put straight back.
extension Control {
    public enum SpotError: LocalizedError {
        case noPicture
        case outsidePicture
        case windowChanged
        case covered(String)

        public var errorDescription: String? {
            switch self {
            case .noPicture: "There's no picture of that window yet. Use look, then give a spot in its picture."
            case .outsidePicture: "That spot is outside the picture. Give x and y in the picture's pixels, from its top-left."
            case .windowChanged: "The window has moved or changed since the picture. Use look again, then give the spot."
            case .covered(let app): "Something else is over that spot, so Case didn't click there. Use look on \(app) again."
            }
        }
    }

    /// What's at a spot: the point on the screen, and the control Accessibility found there, if any.
    public struct Spot: @unchecked Sendable {
        let app: NSRunningApplication
        let window: AXUIElement
        /// Where the window was, so a click after the user's yes can tell it hasn't moved.
        let windowFrame: CGRect
        let point: CGPoint
        /// What Accessibility found at the point, whatever it is.
        let element: AXUIElement
        /// A control Accessibility can press at the spot. Nil when only the pointer can click there.
        let control: AXUIElement?
        /// What Accessibility calls the thing at the spot, or something around it, for the safety check. Empty
        /// when it says nothing.
        public let label: String
    }

    /// The latest picture of a window: where it was on the screen and how much it was shrunk, so a spot in it can
    /// be found on the screen.
    struct Shot: @unchecked Sendable {
        let app: pid_t
        let window: AXUIElement
        /// Where the window was when the picture was taken. If it moves, the picture's spots are wrong.
        let windowFrame: CGRect
        /// The part of the screen in the picture, in points.
        let area: CGRect
        let scale: Double
        let size: CGSize
    }

    private static let lastShot = Mutex<Shot?>(nil)

    static func remember(_ shot: Shot) {
        lastShot.withLock { $0 = shot }
    }

    /// After an action the screen has changed, so only a new picture's spots count.
    public static func forgetPicture() {
        lastShot.withLock { $0 = nil }
    }

    /// The app in the latest picture, where a spot is clicked when no app is named.
    public static func appOfPicture() -> NSRunningApplication? {
        lastShot.withLock { $0?.app }.flatMap { NSRunningApplication(processIdentifier: $0) }
    }

    /// Where a spot in the picture is on the screen, as long as the picture still shows the window as it is.
    static func screenPoint(of spot: CGPoint, in shot: Shot, windowFrameNow: CGRect) throws -> CGPoint {
        guard (0 ..< shot.size.width).contains(spot.x), (0 ..< shot.size.height).contains(spot.y) else {
            throw SpotError.outsidePicture
        }
        guard isSameFrame(shot.windowFrame, windowFrameNow) else { throw SpotError.windowChanged }
        return CGPoint(x: shot.area.minX + spot.x / shot.scale, y: shot.area.minY + spot.y / shot.scale)
    }

    /// Finds what's at a spot in the latest picture of the app's window, without clicking.
    @concurrent
    public static func spot(_ spot: CGPoint, in app: NSRunningApplication) async throws -> Spot {
        try checkNotStopped()
        let window = try await shownWindow(of: app)
        try checkAllowed(app, window: window.title)
        guard let shot = lastShot.withLock({ $0 }), shot.app == app.processIdentifier, CFEqual(shot.window, window.element) else {
            throw SpotError.noPicture
        }
        let frame = Accessibility.attributes(of: window.element).frame
        let point = try screenPoint(of: spot, in: shot, windowFrameNow: frame)
        // What a click there would reach. When another window covers the spot, the app comes forward; if something
        // still does, like Case's own bar or another of the app's windows, nothing is clicked.
        var hit = element(at: point, inside: window.element)
        if hit == nil {
            try await bringForward(app)
            hit = element(at: point, inside: window.element)
        }
        guard let hit else { throw SpotError.covered(app.localizedName ?? "the app") }
        let around = [hit] + ancestors(of: hit).prefix(while: { !CFEqual($0, window.element) })
        let control = around.first { canPress($0, at: point, in: frame) }
        let name = around.prefix(5).lazy.map { label(of: $0, Accessibility.attributes(of: $0)) }.first { !$0.isEmpty } ?? ""
        return Spot(app: app, window: window.element, windowFrame: frame, point: point, element: hit, control: control, label: name)
    }

    /// Clicks what `spot` found: presses its control, or else clicks there with the pointer. The user may have taken
    /// a while to say yes, so the window is checked again first.
    @concurrent
    public static func click(_ spot: Spot) async throws {
        try checkNotStopped()
        guard isSameFrame(Accessibility.attributes(of: spot.window).frame, spot.windowFrame) else { throw SpotError.windowChanged }
        try await pointCursor(at: spot.point, in: spot.app.processIdentifier)
        if let control = spot.control, AXUIElementPerformAction(control, kAXPressAction as CFString) == .success { return }
        try await pointerClick(at: spot.point, in: spot.app, window: spot.window)
    }

    // MARK: Helpers

    /// What a click at a point would reach. Asked of Accessibility for the whole screen, which, like a click,
    /// passes through the see-through windows some apps lay over everything.
    static func hit(at point: CGPoint) -> AXUIElement? {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success else {
            return nil
        }
        return found
    }

    /// What a click at a point would reach, when it's in this window.
    static func element(at point: CGPoint, inside window: AXUIElement) -> AXUIElement? {
        guard let found = hit(at: point), CFEqual(found, window) || ancestors(of: found).contains(where: { CFEqual($0, window) }) else {
            return nil
        }
        return found
    }

    /// Whether pressing this element is the same as clicking the spot.
    private static func canPress(_ element: AXUIElement, at point: CGPoint, in window: CGRect) -> Bool {
        let info = Accessibility.attributes(of: element)
        guard let kind = kind(ofRole: info.role, subrole: info.subrole) else { return false }
        return isPressable(kind, frame: info.frame, window: window, point: point) && actionNames(element).contains(kAXPressAction)
    }

    /// A press acts on the whole control, as if clicked in its middle, so only a control at the spot and small enough
    /// for that to be the same click counts. A big one, like a canvas, a list or the page itself, is clicked with the
    /// pointer at the exact spot, and so are fields, so the cursor lands where it was put.
    static func isPressable(_ kind: Kind, frame: CGRect, window: CGRect, point: CGPoint) -> Bool {
        guard pressedKinds.contains(kind), frame.contains(point) else { return false }
        return isSmallPart(frame, of: window)
    }

    /// Controls a press uses whole. A field, a date's parts and a slider depend on where they're clicked.
    private static let pressedKinds: Set<Kind> = [.button, .link, .checkbox, .option, .dropdown, .menu, .toggle, .tab]
}

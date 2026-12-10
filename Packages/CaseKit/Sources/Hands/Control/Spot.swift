import AppKit
import ApplicationServices
import Synchronization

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

    public struct Spot: @unchecked Sendable {
        let app: NSRunningApplication
        let window: AXUIElement
        let windowFrame: CGRect
        let point: CGPoint
        let element: AXUIElement
        let control: AXUIElement?
        public let label: String

        public var windowTitle: String? { Accessibility.value(window, kAXTitleAttribute) }
    }

    struct Shot: @unchecked Sendable {
        let app: pid_t
        let window: AXUIElement
        let windowFrame: CGRect
        let area: CGRect
        let scale: Double
        let size: CGSize
    }

    private static let lastShot = Mutex<Shot?>(nil)

    static func remember(_ shot: Shot) {
        lastShot.withLock { $0 = shot }
    }

    public static func forgetPicture() {
        lastShot.withLock { $0 = nil }
    }

    public static func appOfPicture() -> NSRunningApplication? {
        lastShot.withLock { $0?.app }.flatMap { NSRunningApplication(processIdentifier: $0) }
    }

    static func screenPoint(of spot: CGPoint, in shot: Shot, windowFrameNow: CGRect) throws -> CGPoint {
        guard (0 ..< shot.size.width).contains(spot.x), (0 ..< shot.size.height).contains(spot.y) else {
            throw SpotError.outsidePicture
        }
        guard isSameFrame(shot.windowFrame, windowFrameNow) else { throw SpotError.windowChanged }
        return CGPoint(x: shot.area.minX + spot.x / shot.scale, y: shot.area.minY + spot.y / shot.scale)
    }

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

    @concurrent
    public static func click(_ spot: Spot) async throws {
        try checkNotStopped()
        guard isSameFrame(Accessibility.attributes(of: spot.window).frame, spot.windowFrame) else { throw SpotError.windowChanged }
        try await pointCursor(at: spot.point, in: spot.app.processIdentifier)
        if let control = spot.control, AXUIElementPerformAction(control, kAXPressAction as CFString) == .success { return }
        try await pointerClick(at: spot.point, in: spot.app, window: spot.window)
    }

    // MARK: Helpers

    static func hit(at point: CGPoint) -> AXUIElement? {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success else {
            return nil
        }
        return found
    }

    static func element(at point: CGPoint, inside window: AXUIElement) -> AXUIElement? {
        guard let found = hit(at: point), CFEqual(found, window) || ancestors(of: found).contains(where: { CFEqual($0, window) }) else {
            return nil
        }
        return found
    }

    private static func canPress(_ element: AXUIElement, at point: CGPoint, in window: CGRect) -> Bool {
        let info = Accessibility.attributes(of: element)
        guard let kind = kind(ofRole: info.role, subrole: info.subrole) else { return false }
        return isPressable(kind, frame: info.frame, window: window, point: point) && actionNames(element).contains(kAXPressAction)
    }

    static func isPressable(_ kind: Kind, frame: CGRect, window: CGRect, point: CGPoint) -> Bool {
        guard pressedKinds.contains(kind), frame.contains(point) else { return false }
        return isSmallPart(frame, of: window)
    }

    private static let pressedKinds: Set<Kind> = [.button, .link, .checkbox, .option, .dropdown, .menu, .toggle, .tab]
}

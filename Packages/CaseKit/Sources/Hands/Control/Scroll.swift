import AppKit
import ApplicationServices
import Synchronization

extension Control {
    public enum ScrollDirection: String, Sendable, CaseIterable {
        /// About a screenful.
        case up, down
        /// All the way.
        case top, bottom

        /// The key a person would press on a web page.
        var key: String {
            switch self {
            case .up: "pageup"
            case .down: "pagedown"
            case .top: "home"
            case .bottom: "end"
            }
        }
    }

    public enum Scrolled: Sendable, Equatable {
        /// It moved. A Mac app also says where it is now, from 0 at the top to 1 at the bottom.
        case moved(position: Double?)
        /// Nothing moved: it was already at the end, or that part doesn't scroll.
        case stayed
        /// The scroll wheel was turned there, which can't tell whether anything moved; the picture after shows it.
        case wheeled
    }

    public enum CantScroll: LocalizedError {
        case nothingScrolls
        /// The keys would only move the cursor in a field's text.
        case stuckInField

        public var errorDescription: String? {
            switch self {
            case .nothingScrolls: "Nothing there scrolls. Give the number of a control inside the part that should scroll."
            case .stuckInField: "The cursor stayed in a text field, where scrolling keys would only move it. Click something on the page first."
            }
        }
    }

    /// Scrolls the window's main part, or the part holding control `number`, without touching the user's mouse.
    /// - A Mac app: its scroll bar is moved, the way dragging it would.
    /// - A web page: Page Down, Page Up, Home or End are pressed, the way a person would, with the app brought to the
    ///   front, since pages ignore keys behind others. They scroll the part that holds focus: the control asked about,
    ///   or the page. Web apps like Gmail scroll a part of the page instead of the page itself, so when the page doesn't
    ///   move, the part in the middle of the window is tried.
    @concurrent
    public static func scroll(_ direction: ScrollDirection, in app: NSRunningApplication, near number: Int? = nil) async throws -> Scrolled {
        try checkNotStopped()
        let window = try await shownWindow(of: app)
        try checkAllowed(app, window: window.title)
        let start = try number.map { try find($0) }
        let area = if let start { enclosingScrollArea(of: start.element) } else { largestScrollArea(in: window.element) }
        // The cursor shows what scrolls: the control it starts from, or a list or panel. A whole page has no one
        // spot, so, as with keys, the cursor stays away.
        if let start {
            try await pointCursor(at: start.element)
        } else if let area, !isMostOf(Accessibility.attributes(of: window.element).frame, Accessibility.attributes(of: area).frame) {
            try await pointCursor(at: area)
        }
        if let area, let bar = verticalBar(of: area) {
            return try await moveBar(bar, of: area, direction)
        }
        guard let page = start.map(\.element).flatMap(webArea(holding:)) ?? area.flatMap(webArea(in:)) else {
            throw CantScroll.nothingScrolls
        }
        try await bringForward(app)
        let controls = WebControls(in: page)
        if let start {
            // A field would take the keys as moving its cursor, so a field's part is scrolled from the page.
            return try await press(direction, on: start.kind.takesText ? page : start.element, watching: controls, in: app)
        }
        // Sites found to scroll a part of the page start there, so each scroll doesn't first wait on the page.
        let site = Site(app: app, page: page)
        let tries = [page, controls.nearestMiddle(of: page)].compactMap(\.self)
        for element in scrollsAPart.withLock({ $0.contains(site) }) ? tries.reversed() : tries {
            if try await press(direction, on: element, watching: controls, in: app) != .stayed {
                let partWorked = element != page
                scrollsAPart.withLock { sites in
                    if partWorked { sites.insert(site) } else { sites.remove(site) }
                }
                return .moved(position: nil)
            }
        }
        return .stayed
    }

    /// Scrolls the part of the window at a spot in the latest picture, like a chat beside a list of chats. A Mac app's
    /// part with a scroll bar has it moved, without touching the pointer. Anything else, a web page or an app that
    /// keeps its lists to itself, gets the real scroll wheel turned at the spot, the way a person would.
    @concurrent
    public static func scroll(_ direction: ScrollDirection, in app: NSRunningApplication, at spot: CGPoint) async throws -> Scrolled {
        let found = try await Control.spot(spot, in: app)
        try await pointCursor(at: found.point, in: app.processIdentifier)
        if !isOnWebPage(found.element), let area = enclosingScrollArea(of: found.element), let bar = verticalBar(of: area) {
            return try await moveBar(bar, of: area, direction)
        }
        try await pointerScroll(direction, by: wheelDistance(direction, window: found.windowFrame), at: found.point, in: app,
                                window: found.window)
        return .wheeled
    }

    /// A screenful is most of the window; the top or bottom is ten of them, far enough for most lists and chats.
    static func wheelDistance(_ direction: ScrollDirection, window: CGRect) -> Double {
        let screenful = 0.8 * window.height
        return direction == .top || direction == .bottom ? 10 * screenful : screenful
    }

    /// Sites like Gmail and Notion, whose pages scroll a part instead of the whole.
    private static let scrollsAPart = Mutex<Set<Site>>([])

    /// A website in an app: Gmail and an ordinary page in Chrome scroll differently.
    struct Site: Hashable, Sendable {
        let app: pid_t
        let host: String

        init(app: NSRunningApplication, page: AXUIElement) {
            self.app = app.processIdentifier
            host = (Accessibility.value(page, "AXURL") as URL?)?.host() ?? ""
        }
    }

    /// Focuses `element` and presses the key; then watches whether anything on the page moved, and once it has,
    /// waits for it to stop: pages scroll smoothly, and a list taken mid-way would show where it was passing.
    private static func press(_ direction: ScrollDirection, on element: AXUIElement, watching controls: WebControls,
                              in app: NSRunningApplication) async throws -> Scrolled {
        guard try await focusOutsideFields(element, app: app) else { throw CantScroll.stuckInField }
        let before = controls.places()
        try await Keys.press(KeyCombo(direction.key)!, to: app.processIdentifier)
        // A busy page can take most of a second to start moving. Deciding too early would be worse than slow: with
        // no control given, the part in the middle would be scrolled as well.
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(100))
            if controls.places() != before {
                try await controls.waitUntilStill()
                return .moved(position: nil)
            }
        }
        return .stayed
    }

    // MARK: Mac apps

    private static func moveBar(_ bar: AXUIElement, of area: AXUIElement, _ direction: ScrollDirection) async throws -> Scrolled {
        let now = (Accessibility.value(bar, kAXValueAttribute) as NSNumber?)?.doubleValue ?? 0
        let shown = Accessibility.attributes(of: area).frame.height
        // What's inside the scroll area is as tall as the whole list. An app that doesn't say gets a guess of four
        // screens, so a screenful is still a fair step.
        let whole = (Accessibility.value(area, "AXContents") as [AXUIElement]?)?.first.map { Accessibility.attributes(of: $0).frame.height }
        let next = barPosition(from: now, direction, shown: shown, whole: whole ?? shown * 4)
        guard abs(next - now) > 0.001 else { return .stayed }
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, next as CFNumber)
        try await Task.sleep(for: .milliseconds(100))
        let after = (Accessibility.value(bar, kAXValueAttribute) as NSNumber?)?.doubleValue ?? next
        return abs(after - now) > 0.001 ? .moved(position: after) : .stayed
    }

    /// Where the scroll bar goes, from 0 to 1: a screenful is most of what shows, so a line or two stays in view.
    static func barPosition(from now: Double, _ direction: ScrollDirection, shown: Double, whole: Double) -> Double {
        let screenful = 0.9 * shown / max(whole - shown, 1)
        return switch direction {
        case .top: 0
        case .bottom: 1
        case .up: max(0, now - screenful)
        case .down: min(1, now + screenful)
        }
    }

    private static func verticalBar(of area: AXUIElement) -> AXUIElement? {
        let bar: AXUIElement? = Accessibility.value(area, kAXVerticalScrollBarAttribute)
        var settable = DarwinBoolean(false)
        guard let bar, AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue else { return nil }
        return bar
    }

    // MARK: Finding what scrolls

    private static func enclosingScrollArea(of element: AXUIElement) -> AXUIElement? {
        ancestors(of: element).first { Accessibility.value($0, kAXRoleAttribute) == kAXScrollAreaRole as String }
    }

    /// The window's main scrolling part: the biggest one, like a page next to a sidebar.
    private static func largestScrollArea(in window: AXUIElement) -> AXUIElement? {
        var best: (element: AXUIElement, size: Double)?
        var stack = [window], visited = 0
        while let element = stack.popLast(), visited < 3_000 {
            visited += 1
            let info = Accessibility.attributes(of: element)
            if info.role == kAXScrollAreaRole {
                let size = info.frame.width * info.frame.height
                if size > best?.size ?? 0 { best = (element, size) }
            }
            // A web page's own parts are made of groups, not scroll areas; there's no need to look inside it.
            if info.role != "AXWebArea" { stack += info.children }
        }
        return best?.element
    }

    private static func webArea(in area: AXUIElement) -> AXUIElement? {
        Accessibility.children(area).first { Accessibility.value($0, kAXRoleAttribute) == "AXWebArea" }
    }

    /// Focuses something to scroll, and says whether focus ended up outside every field.
    private static func focusOutsideFields(_ element: AXUIElement, app: NSRunningApplication) async throws -> Bool {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        for _ in 0 ..< 5 {
            if focus(in: app) == .other { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}

/// The controls on a web page and where they sit. A page's own header and sidebar never move; what scrolls,
/// whether the page or a part of it like Gmail's message list, takes its controls with it.
private struct WebControls {
    private let found: [(element: AXUIElement, kind: Control.Kind, frame: CGRect)]

    init(in page: AXUIElement) {
        var found: [(AXUIElement, Control.Kind, CGRect)] = [], stack = [page], visited = 0
        while let element = stack.popLast(), visited < 8_000, found.count < Control.mostControls {
            visited += 1
            let info = Accessibility.attributes(of: element)
            if let kind = Control.kind(ofRole: info.role) {
                found.append((element, kind, info.frame))
                if !kind.takesText { continue }
            }
            stack += info.children.reversed()
        }
        self.found = found
    }

    /// Where each control's top is now. Only positions are read, so watching stays quick.
    func places() -> [CGFloat] {
        found.map { control in
            guard let value: AXValue = Accessibility.value(control.element, kAXPositionAttribute) else { return -1 }
            var point = CGPoint.zero
            AXValueGetValue(value, .cgPoint, &point)
            return point.y
        }
    }

    /// Waits until nothing has moved for a moment, for up to a second and a half.
    func waitUntilStill() async throws {
        var last = places()
        for _ in 0 ..< 15 {
            try await Task.sleep(for: .milliseconds(100))
            let now = places()
            if now == last { return }
            last = now
        }
    }

    /// The showing control nearest the middle of the page, across and down, that isn't a field: in Gmail, part of
    /// the message list; in Notion, part of the page rather than the sidebar.
    func nearestMiddle(of page: AXUIElement) -> AXUIElement? {
        let middle = Accessibility.attributes(of: page).frame
        let distance = { (frame: CGRect) in hypot(frame.midX - middle.midX, frame.midY - middle.midY) }
        return found.filter { !$0.kind.takesText && !Control.isOutOfView($0.frame) }
            .min { distance($0.frame) < distance($1.frame) }?.element
    }
}

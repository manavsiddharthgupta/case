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
        /// Nothing moved on a web page whose app is behind others. Pages in Notion, and whole pages in Chrome, only
        /// scroll while their app is in front.
        case stayedBehind(app: String)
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
    /// - A web page: Page Down, Page Up, Home or End are pressed, the way a person would. They scroll the part that
    ///   holds focus: the control asked about, or the page. Web apps like Gmail scroll a part of the page instead of
    ///   the page itself, so when the page doesn't move, the part in the middle of the window is tried.
    @concurrent
    public static func scroll(_ direction: ScrollDirection, in app: NSRunningApplication, near number: Int? = nil) async throws -> Scrolled {
        try checkNotStopped()
        let window = try await Accessibility.frontWindow(of: app)
        try checkAllowed(app, window: window.title)
        let start = try number.map { try find($0) }
        let area = if let start { enclosingScrollArea(of: start.element) } else { largestScrollArea(in: window.element) }
        if let area, let bar = verticalBar(of: area) {
            return try await moveBar(bar, of: area, direction)
        }
        guard let page = start.map(\.element).flatMap(webArea(holding:)) ?? area.flatMap(webArea(in:)) else {
            throw CantScroll.nothingScrolls
        }
        let controls = WebControls(in: page)
        if let start {
            // A field would take the keys as moving its cursor, so a field's part is scrolled from the page.
            let scrolled = try await press(direction, on: start.kind.takesText ? page : start.element, watching: controls, in: app)
            return behind(scrolled, app)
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
        return behind(.stayed, app)
    }

    private static func behind(_ scrolled: Scrolled, _ app: NSRunningApplication) -> Scrolled {
        scrolled == .stayed && !app.isActive ? .stayedBehind(app: app.localizedName ?? "The app") : scrolled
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

    /// Focuses `element` and presses the key; then watches whether anything on the page moved.
    private static func press(_ direction: ScrollDirection, on element: AXUIElement, watching controls: WebControls,
                              in app: NSRunningApplication) async throws -> Scrolled {
        guard try await focusOutsideFields(element, app: app) else { throw CantScroll.stuckInField }
        let before = controls.places()
        try await Keys.press(KeyCombo(direction.key)!, to: app.processIdentifier)
        // A busy page can take most of a second to start moving. Deciding too early would be worse than slow: with
        // no control given, the part in the middle would be scrolled as well.
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(100))
            if controls.places() != before { return .moved(position: nil) }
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

    private static func webArea(holding element: AXUIElement) -> AXUIElement? {
        ([element] + ancestors(of: element)).first { Accessibility.value($0, kAXRoleAttribute) == "AXWebArea" }
    }

    private static func webArea(in area: AXUIElement) -> AXUIElement? {
        Accessibility.children(area).first { Accessibility.value($0, kAXRoleAttribute) == "AXWebArea" }
    }

    private static func ancestors(of element: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = [], current = element
        while found.count < 60, let parent: AXUIElement = Accessibility.value(current, kAXParentAttribute) {
            found.append(parent)
            current = parent
        }
        return found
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

    /// The showing control nearest the middle of the page, across and down, that isn't a field: in Gmail, part of
    /// the message list; in Notion, part of the page rather than the sidebar.
    func nearestMiddle(of page: AXUIElement) -> AXUIElement? {
        let middle = Accessibility.attributes(of: page).frame
        let distance = { (frame: CGRect) in hypot(frame.midX - middle.midX, frame.midY - middle.midY) }
        return found.filter { !$0.kind.takesText && !Control.isOutOfView($0.frame) }
            .min { distance($0.frame) < distance($1.frame) }?.element
    }
}

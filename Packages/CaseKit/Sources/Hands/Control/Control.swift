import AppKit
import ApplicationServices
import CaseCore
import Safety
import Synchronization

/// Case using an app's window like a person would, through Accessibility and without moving the user's pointer.
/// `controls` lists what's in the front window, numbered; the actions take those numbers.
public enum Control {
    /// What sort of control something is, named the way Claude reads it in a list.
    public enum Kind: String, Sendable, CustomStringConvertible {
        case button, link, checkbox, option, dropdown, menu, slider, toggle, tab, date
        case textField = "text field"
        case textBox = "text box"

        public var description: String { rawValue }

        /// Takes typed text: a one-line field or a box.
        public var takesText: Bool { self == .textField || self == .textBox }

        /// Ticked or chosen, or not: a checkbox, or one option of several.
        public var canBeOn: Bool { self == .checkbox || self == .option }
    }

    /// One thing in a window that can be used: a button, a field, a dropdown.
    public struct Item: Sendable, Equatable {
        public var number: Int
        public var kind: Kind
        public var label: String
        /// What a field or dropdown shows. A date reads like "1995-04-12".
        public var value: String?
        /// Whether a checkbox is ticked or an option chosen.
        public var isOn: Bool?
        public var isEnabled: Bool
        /// Further down (or up) the page; acting on it scrolls it into view first.
        public var isOutOfView: Bool

        public init(number: Int, kind: Kind, label: String, value: String? = nil, isOn: Bool? = nil,
                    isEnabled: Bool = true, isOutOfView: Bool = false) {
            self.number = number
            self.kind = kind
            self.label = label
            self.value = value
            self.isOn = isOn
            self.isEnabled = isEnabled
            self.isOutOfView = isOutOfView
        }
    }

    /// What `controls` found in a window.
    public struct Listing: Sendable, Equatable {
        public var app: String
        public var title: String
        public var items: [Item]
        /// Controls past the limit, or with nothing to call them by.
        public var leftOut: Int

        public init(app: String, title: String, items: [Item], leftOut: Int) {
            self.app = app
            self.title = title
            self.items = items
            self.leftOut = leftOut
        }
    }

    // MARK: Listing

    private static let kinds: [String: Kind] = [
        kAXButtonRole: .button, "AXLink": .link, kAXCheckBoxRole: .checkbox, kAXRadioButtonRole: .option,
        kAXPopUpButtonRole: .dropdown, kAXMenuButtonRole: .menu, kAXTextFieldRole: .textField, kAXTextAreaRole: .textBox,
        kAXComboBoxRole: .textField, kAXSliderRole: .slider, kAXDisclosureTriangleRole: .toggle, "AXTab": .tab,
        "AXDateField": .date, nativeDate: .date,
    ]

    /// What sort of control an element with this role is, if it's one at all.
    static func kind(ofRole role: String, subrole: String? = nil) -> Kind? {
        kinds[role] ?? (subrole == "AXTabButton" ? .tab : nil)
    }

    /// Chrome squeezes a control scrolled out of view, off the page or out of a part that scrolls on its own, to a
    /// height of 1 or 0. Positions aren't checked: Chrome's go stale when its window moves.
    static func isOutOfView(_ frame: CGRect) -> Bool {
        frame.height <= 1
    }

    static let mostControls = 150
    /// Controls looked at before choosing which to list; a busy page like Gmail has a few hundred.
    private static let mostCandidates = 400
    private static let mostElements = 8_000

    /// The last list: the window it came from, and the elements behind its numbers, so an action works on exactly
    /// what Claude saw.
    private static let listed = Mutex<LastList>(LastList())
    struct LastList: @unchecked Sendable {
        var app: pid_t?
        var window: AXUIElement?
        var controls: [Int: Listed] = [:]
    }
    struct Listed: @unchecked Sendable {
        var element: AXUIElement
        var kind: Kind
        var label: String
        /// Where it was when listed, for finding a field the page swapped for a new one in the same spot.
        var frame: CGRect
    }

    @concurrent
    public static func controls(in app: NSRunningApplication) async throws -> Listing {
        let window = try await shownWindow(of: app)
        try checkAllowed(app, window: window.title)
        var found: [(item: Item, element: AXUIElement, frame: CGRect)] = [], leftOut = 0
        var stack = [window.element], seen: Set<Accessibility.Element> = []
        while let element = stack.popLast(), seen.count < mostElements {
            guard seen.insert(Accessibility.Element(element: element)).inserted else { continue }
            let info = Accessibility.attributes(of: element)
            if let kind = kind(ofRole: info.role, subrole: info.subrole) {
                let label = label(of: element, info)
                let isOutOfView = isOutOfView(info.frame)
                let canReach = !isOutOfView || actionNames(element).contains(scrollToVisible)
                if canReach, !label.isEmpty || kind.takesText || kind == .date, found.count < mostCandidates {
                    let item = Item(number: 0, kind: kind, label: label, value: value(of: element, kind, info),
                                    isOn: isOn(element, kind), isEnabled: info.isEnabled, isOutOfView: isOutOfView)
                    found.append((item, element, info.frame))
                } else {
                    leftOut += 1
                }
                // The text inside a button, and the day, month and year inside a date, aren't controls of their own.
                if kind != .menu && !kind.takesText { continue }
            }
            stack += info.children.reversed()
        }
        let kept = chosen(outOfView: found.map(\.item.isOutOfView), most: mostControls)
        leftOut += found.count - kept.count
        found = kept.enumerated().map { number, index in
            var control = found[index]
            control.item.number = number + 1
            return control
        }
        let controls = Dictionary(uniqueKeysWithValues: found.map {
            ($0.item.number, Listed(element: $0.element, kind: $0.item.kind, label: $0.item.label, frame: $0.frame))
        })
        listed.withLock { $0 = LastList(app: app.processIdentifier, window: window.element, controls: controls) }
        return Listing(app: window.app, title: window.title, items: found.map(\.item), leftOut: leftOut)
    }

    /// Which controls to list when there are too many: everything showing first, then what's further down, kept in
    /// the window's own order. Otherwise a page's header and sidebar fill the list and the rows the user scrolled to
    /// are left out.
    static func chosen(outOfView: [Bool], most: Int) -> [Int] {
        let showing = outOfView.indices.filter { !outOfView[$0] }
        let further = outOfView.indices.filter { outOfView[$0] }
        return (showing + further).prefix(most).sorted()
    }

    /// The name a person would use: its title, its description, or the words inside it.
    static func label(of element: AXUIElement, _ info: Accessibility.Attributes) -> String {
        if let name = [info.title, info.description].compactMap(\.self).first(where: { !$0.isEmpty }) { return short(name) }
        if let placeholder: String = Accessibility.value(element, kAXPlaceholderValueAttribute), !placeholder.isEmpty {
            return short(placeholder)
        }
        var words: [String] = [], stack = info.children, visited = 0
        while let child = stack.popLast(), visited < 30 {
            visited += 1
            let inner = Accessibility.attributes(of: child)
            if inner.role == kAXStaticTextRole, let text = inner.value ?? inner.title { words.append(text) }
            if inner.role == kAXImageRole, let text = inner.description { words.append(text) }
            stack += inner.children.reversed()
        }
        return short(words.joined(separator: " "))
    }

    /// What it shows: a field's text (never a password's), a dropdown's choice, a date's parts.
    private static func value(of element: AXUIElement, _ kind: Kind, _ info: Accessibility.Attributes) -> String? {
        switch kind {
        case .textField, .textBox: info.isSecure ? nil : info.value ?? ""
        case .dropdown: info.value
        case .date: info.role == nativeDate ? nativeDay(of: element) : DateParts(in: element).shown
        default: nil
        }
    }

    /// Checkboxes and options report the number 1 when ticked or chosen.
    private static func isOn(_ element: AXUIElement, _ kind: Kind) -> Bool? {
        guard kind.canBeOn else { return nil }
        return (Accessibility.value(element, kAXValueAttribute) as NSNumber?)?.intValue == 1
    }

    /// A Mac app's date picker. It holds a whole date; web pages' date fields have a box for each part.
    static let nativeDate = "AXDateTimeArea"

    /// The day a Mac date picker shows, as "1995-04-12".
    static func nativeDay(of element: AXUIElement) -> String {
        guard let date: Date = Accessibility.value(element, kAXValueAttribute) else { return "" }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return DateParts.written(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    private static func short(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).shortened(to: 80)
    }

    // MARK: Acting

    /// For asking the user before an action, and for the notch's step line.
    public static func label(of number: Int) -> String? {
        listed.withLock { $0.controls[number]?.label }
    }

    /// What sort of control a number was in the last list.
    public static func kind(of number: Int) -> Kind? {
        listed.withLock { $0.controls[number]?.kind }
    }

    /// The app the last list came from, where actions by number happen.
    public static func appOfList() -> NSRunningApplication? {
        listed.withLock { $0.app }.flatMap { NSRunningApplication(processIdentifier: $0) }
    }

    /// The last list's controls, by number, when it came from this window.
    static func listedControls(in window: AXUIElement) -> [Int: Listed] {
        listed.withLock { last in
            guard let listedWindow = last.window, CFEqual(listedWindow, window) else { return [:] }
            return last.controls
        }
    }

    @concurrent
    public static func click(_ number: Int) async throws {
        try checkNotStopped()
        let control = try find(number)
        try await bringIntoView(control)
        try await pointCursor(at: control.element)
        let actions = actionNames(control.element)
        let action = actions.contains(kAXPressAction) ? kAXPressAction : actions.contains("AXPick") ? "AXPick" : nil
        guard let action, AXUIElementPerformAction(control.element, action as CFString) == .success else {
            throw ScreenError.cantClick(control.label.isEmpty ? "That control" : control.label)
        }
    }

    /// The same letters and digits in the same order. Phone and card fields add their own spaces and dashes.
    static func sameText(_ shown: String, _ typed: String) -> Bool {
        let plain = { (text: String) in text.filter { $0.isLetter || $0.isNumber } }
        return shown == typed || plain(shown) == plain(typed)
    }

    // MARK: Helpers

    private static let scrollToVisible = "AXScrollToVisible"

    /// Scrolls a control the page has out of view to where it can be seen, so the user can watch and its
    /// position is real. Returns where it is now.
    @discardableResult
    static func bringIntoView(_ control: Listed) async throws -> CGRect {
        var frame = Accessibility.attributes(of: control.element).frame
        guard isOutOfView(frame) else { return frame }
        AXUIElementPerformAction(control.element, scrollToVisible as CFString)
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(50))
            frame = Accessibility.attributes(of: control.element).frame
            if !isOutOfView(frame) { break }
        }
        return frame
    }

    // MARK: Where Case may work

    /// An app, window or action Case stays out of; the reason is for Claude.
    public struct Refused: LocalizedError {
        public let reason: String
        public var errorDescription: String? { reason }
    }

    /// Case never works in itself, in Passwords or Keychain Access, or in the settings that hand out permissions.
    static func checkAllowed(_ app: NSRunningApplication, window title: String) throws {
        if app == .current { throw Refused(reason: "Case doesn't use its own window.") }
        if let reason = ControlPolicy.refusal(app: app.bundleIdentifier, window: title) {
            forgetList()
            throw Refused(reason: reason)
        }
    }

    /// The app's front window. Chrome and apps built like it share a page only while it's drawn, so one that hasn't
    /// yet is brought forward first.
    static func shownWindow(of app: NSRunningApplication) async throws -> Accessibility.Window {
        do {
            return try await Accessibility.frontWindow(of: app)
        } catch ScreenError.hidden {
            try await bringForward(app)
            return try await Accessibility.frontWindow(of: app)
        }
    }

    /// The title of the window the app has in front, without waiting for it like `Accessibility.frontWindow`.
    static func frontWindowTitle(of app: NSRunningApplication) -> String {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        let window: AXUIElement? = Accessibility.value(root, kAXFocusedWindowAttribute)
        return window.flatMap { Accessibility.value($0, kAXTitleAttribute) } ?? ""
    }

    /// After a refusal, nothing from an earlier list can be acted on.
    static func forgetList() {
        listed.withLock { $0 = LastList() }
    }

    static func find(_ number: Int) throws -> Listed {
        guard let (app, listedControl) = listed.withLock({ last in last.app.flatMap { app in last.controls[number].map { (app, $0) } } })
        else { throw ScreenError.staleControl }
        var control = listedControl
        // A control that's been removed stops answering.
        if Accessibility.value(control.element, kAXRoleAttribute) as String? != nil { return control }
        // Unless it's a field the page swapped for a new one in the same spot, like Wikipedia's search box once
        // it's clicked: then the number means the new one.
        guard control.kind.takesText, let replacement = replacement(at: control.frame, in: app) else {
            throw ScreenError.staleControl
        }
        control.element = replacement
        listed.withLock { last in
            if last.controls[number].map({ CFEqual($0.element, listedControl.element) }) == true {
                last.controls[number]?.element = replacement
            }
        }
        return control
    }

    /// The web page an element is part of, or is: in a browser, or an app built from one.
    static func webArea(holding element: AXUIElement) -> AXUIElement? {
        ([element] + ancestors(of: element)).first { Accessibility.value($0, kAXRoleAttribute) == "AXWebArea" }
    }

    static func isOnWebPage(_ element: AXUIElement) -> Bool {
        webArea(holding: element) != nil
    }

    /// Its parent, the parent's parent, and so on up to the window.
    static func ancestors(of element: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = [], current = element
        while found.count < 60, let parent: AXUIElement = Accessibility.value(current, kAXParentAttribute) {
            found.append(parent)
            current = parent
        }
        return found
    }

    static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }
}

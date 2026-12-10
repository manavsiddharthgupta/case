import AppKit
import ApplicationServices
import CaseCore
import Safety
import Synchronization

public enum Control {
    public enum Kind: String, Sendable, CustomStringConvertible {
        case button, link, checkbox, option, dropdown, menu, slider, toggle, tab, date
        case textField = "text field"
        case textBox = "text box"

        public var description: String { rawValue }

        public var takesText: Bool { self == .textField || self == .textBox }

        public var canBeOn: Bool { self == .checkbox || self == .option }
    }

    public struct Item: Sendable, Equatable {
        public var number: Int
        public var kind: Kind
        public var label: String
        public var value: String?
        public var isOn: Bool?
        public var isEnabled: Bool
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

    public struct Listing: Sendable, Equatable {
        public var app: String
        public var title: String
        public var items: [Item]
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

    static func kind(ofRole role: String, subrole: String? = nil) -> Kind? {
        kinds[role] ?? (subrole == "AXTabButton" ? .tab : nil)
    }

    static func isOutOfView(_ frame: CGRect) -> Bool {
        frame.height <= 1
    }

    static let mostControls = 150
    private static let mostCandidates = 400
    private static let mostElements = 8_000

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

    static func chosen(outOfView: [Bool], most: Int) -> [Int] {
        let showing = outOfView.indices.filter { !outOfView[$0] }
        let further = outOfView.indices.filter { outOfView[$0] }
        return (showing + further).prefix(most).sorted()
    }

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

    private static func value(of element: AXUIElement, _ kind: Kind, _ info: Accessibility.Attributes) -> String? {
        switch kind {
        case .textField, .textBox: info.isSecure ? nil : info.value ?? ""
        case .dropdown: info.value
        case .date: info.role == nativeDate ? nativeDay(of: element) : DateParts(in: element).shown
        default: nil
        }
    }

    private static func isOn(_ element: AXUIElement, _ kind: Kind) -> Bool? {
        guard kind.canBeOn else { return nil }
        return (Accessibility.value(element, kAXValueAttribute) as NSNumber?)?.intValue == 1
    }

    static let nativeDate = "AXDateTimeArea"

    static func nativeDay(of element: AXUIElement) -> String {
        guard let date: Date = Accessibility.value(element, kAXValueAttribute) else { return "" }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return DateParts.written(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    private static func short(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).shortened(to: 80)
    }

    // MARK: Acting

    public static func label(of number: Int) -> String? {
        listed.withLock { $0.controls[number]?.label }
    }

    public static func kind(of number: Int) -> Kind? {
        listed.withLock { $0.controls[number]?.kind }
    }

    public static func appOfList() -> NSRunningApplication? {
        listed.withLock { $0.app }.flatMap { NSRunningApplication(processIdentifier: $0) }
    }

    public static func windowTitleOfList() -> String? {
        listed.withLock { last in last.window.flatMap { Accessibility.value($0, kAXTitleAttribute) as String? } }
    }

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

    static func sameText(_ shown: String, _ typed: String) -> Bool {
        let plain = { (text: String) in text.filter { $0.isLetter || $0.isNumber } }
        return shown == typed || plain(shown) == plain(typed)
    }

    // MARK: Helpers

    private static let scrollToVisible = "AXScrollToVisible"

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

    public struct Refused: LocalizedError {
        public let reason: String
        public var errorDescription: String? { reason }
    }

    static func checkAllowed(_ app: NSRunningApplication, window title: String) throws {
        if app == .current { throw Refused(reason: "Case doesn't use its own window.") }
        if let reason = ControlPolicy.refusal(app: app.bundleIdentifier, window: title) {
            forgetList()
            throw Refused(reason: reason)
        }
    }

    static func shownWindow(of app: NSRunningApplication) async throws -> Accessibility.Window {
        do {
            return try await Accessibility.frontWindow(of: app)
        } catch ScreenError.hidden {
            try await bringForward(app)
            return try await Accessibility.frontWindow(of: app)
        }
    }

    static func frontWindowTitle(of app: NSRunningApplication) -> String {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        let window: AXUIElement? = Accessibility.value(root, kAXFocusedWindowAttribute)
        return window.flatMap { Accessibility.value($0, kAXTitleAttribute) } ?? ""
    }

    static func forgetList() {
        listed.withLock { $0 = LastList() }
    }

    static func find(_ number: Int) throws -> Listed {
        guard let (app, listedControl) = listed.withLock({ last in last.app.flatMap { app in last.controls[number].map { (app, $0) } } })
        else { throw ScreenError.staleControl }
        var control = listedControl
        if Accessibility.value(control.element, kAXRoleAttribute) as String? != nil { return control }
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

    static func webArea(holding element: AXUIElement) -> AXUIElement? {
        ([element] + ancestors(of: element)).first { Accessibility.value($0, kAXRoleAttribute) == "AXWebArea" }
    }

    static func isOnWebPage(_ element: AXUIElement) -> Bool {
        webArea(holding: element) != nil
    }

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

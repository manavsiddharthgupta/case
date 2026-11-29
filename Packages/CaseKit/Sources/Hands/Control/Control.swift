import AppKit
import ApplicationServices
import CaseCore
import Synchronization

/// Case using an app's window like a person would, through Accessibility and without moving the user's pointer.
/// `controls` lists what's in the front window, numbered; the actions take those numbers.
public enum Control {
    /// One thing in a window that can be used: a button, a field, a dropdown.
    public struct Item: Sendable, Equatable {
        public var number: Int
        /// "button", "text field", "dropdown", "date", "checkbox", …
        public var kind: String
        public var label: String
        /// What a field or dropdown shows. A date reads like "1995-04-12".
        public var value: String?
        /// Whether a checkbox is ticked or an option chosen.
        public var isOn: Bool?
        public var isEnabled: Bool
        /// Further down (or up) the page; acting on it scrolls it into view first.
        public var isOutOfView: Bool

        public init(number: Int, kind: String, label: String, value: String? = nil, isOn: Bool? = nil,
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

    private static let kinds: [String: String] = [
        kAXButtonRole: "button", "AXLink": "link", kAXCheckBoxRole: "checkbox", kAXRadioButtonRole: "option",
        kAXPopUpButtonRole: "dropdown", kAXMenuButtonRole: "menu", kAXTextFieldRole: "text field", kAXTextAreaRole: "text box",
        kAXComboBoxRole: "text field", kAXSliderRole: "slider", kAXDisclosureTriangleRole: "toggle", "AXTab": "tab",
        "AXDateField": "date", "AXDateTimeArea": "date",
    ]
    private static let mostControls = 150
    private static let mostElements = 8_000

    /// The elements behind the numbers in the last list, so an action works on exactly what Claude saw.
    private static let listed = Mutex<[Int: Listed]>([:])
    struct Listed: @unchecked Sendable {
        var element: AXUIElement
        var kind: String
        var label: String
    }

    @concurrent
    public static func controls(in app: NSRunningApplication) async throws -> Listing {
        let window = try await Accessibility.frontWindow(of: app)
        try checkAllowed(app, window: window.title)
        var found: [(item: Item, element: AXUIElement)] = [], leftOut = 0
        var stack = [window.element], seen: Set<Accessibility.Element> = []
        while let element = stack.popLast(), seen.count < mostElements {
            guard seen.insert(Accessibility.Element(element: element)).inserted else { continue }
            let info = Accessibility.attributes(of: element)
            if let kind = kinds[info.role] ?? (info.subrole == "AXTabButton" ? "tab" : nil) {
                let label = label(of: element, info)
                // A control scrolled out of view has no height. Positions aren't checked: Chrome's go stale when its window moves.
                let isOutOfView = info.frame.height <= 0
                let canReach = !isOutOfView || actionNames(element).contains(scrollToVisible)
                if canReach, !label.isEmpty || kind.hasPrefix("text") || kind == "date", found.count < mostControls {
                    let item = Item(number: found.count + 1, kind: kind, label: label, value: value(of: element, kind, info),
                                    isOn: isOn(element, kind), isEnabled: info.isEnabled, isOutOfView: isOutOfView)
                    found.append((item, element))
                } else {
                    leftOut += 1
                }
                // The text inside a button, and the day, month and year inside a date, aren't controls of their own.
                if kind != "menu" && !kind.hasPrefix("text") { continue }
            }
            stack += info.children.reversed()
        }
        listed.withLock {
            $0 = Dictionary(uniqueKeysWithValues: found.map { ($0.item.number, Listed(element: $0.element, kind: $0.item.kind, label: $0.item.label)) })
        }
        return Listing(app: window.app, title: window.title, items: found.map(\.item), leftOut: leftOut)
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
    private static func value(of element: AXUIElement, _ kind: String, _ info: Accessibility.Attributes) -> String? {
        switch kind {
        case "text field", "text box": info.isSecure ? nil : info.value ?? ""
        case "dropdown": info.value
        case "date": info.role == nativeDate ? nativeDay(of: element) : DateParts(in: element).shown
        default: nil
        }
    }

    /// Checkboxes and options report the number 1 when ticked or chosen.
    private static func isOn(_ element: AXUIElement, _ kind: String) -> Bool? {
        guard kind == "checkbox" || kind == "option" else { return nil }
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
        listed.withLock { $0[number]?.label }
    }

    /// "text field", "dropdown", "date", …, from the last list.
    public static func kind(of number: Int) -> String? {
        listed.withLock { $0[number]?.kind }
    }

    @concurrent
    public static func click(_ number: Int) async throws {
        try checkNotStopped()
        let control = try find(number)
        try await bringIntoView(control)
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
        guard frame.height <= 0 else { return frame }
        AXUIElementPerformAction(control.element, scrollToVisible as CFString)
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(50))
            frame = Accessibility.attributes(of: control.element).frame
            if frame.height > 0 { break }
        }
        return frame
    }

    /// After a refusal, nothing from an earlier list can be acted on.
    static func forgetList() {
        listed.withLock { $0 = [:] }
    }

    static func find(_ number: Int) throws -> Listed {
        guard let control = listed.withLock({ $0[number] }),
              // A control that's been removed stops answering.
              Accessibility.value(control.element, kAXRoleAttribute) as String? != nil
        else { throw ScreenError.staleControl }
        return control
    }

    static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }
}

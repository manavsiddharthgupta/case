import AppKit
import ApplicationServices
import CaseCore
import Synchronization

/// Clicking and typing in the user's apps through Accessibility, without moving their pointer.
/// `controls` lists what can be used in the front window, numbered; `click` and `type` take those numbers.
public enum ScreenControl {
    public struct Control: Sendable, Equatable {
        public var number: Int
        /// "button", "link", "text field", …
        public var kind: String
        public var label: String
        /// What's typed in a text field.
        public var value: String?
        public var isEnabled: Bool
    }

    public struct Controls: Sendable, Equatable {
        public var app: String
        public var title: String
        public var list: [Control]
        /// Controls scrolled out of view or past the limit, left out of the list.
        public var leftOut: Int
    }

    private static let kinds: [String: String] = [
        kAXButtonRole: "button", "AXLink": "link", kAXCheckBoxRole: "checkbox", kAXRadioButtonRole: "option",
        kAXPopUpButtonRole: "menu", kAXMenuButtonRole: "menu", kAXTextFieldRole: "text field", kAXTextAreaRole: "text box",
        kAXComboBoxRole: "text field", kAXSliderRole: "slider", kAXDisclosureTriangleRole: "toggle", "AXTab": "tab",
    ]
    private static let mostControls = 150
    private static let mostElements = 8_000

    /// The elements behind the numbers in the last list, so a click acts on exactly what Claude saw.
    private static let listed = Mutex<[Int: Listed]>([:])
    private struct Listed: @unchecked Sendable {
        var element: AXUIElement
        var label: String
    }

    // MARK: Listing

    @concurrent
    public static func controls(in app: NSRunningApplication) async throws -> Controls {
        let window = try await Accessibility.frontWindow(of: app)
        var found: [(control: Control, element: AXUIElement)] = [], leftOut = 0
        var stack = [window.element], seen: Set<Accessibility.Element> = []
        while let element = stack.popLast(), seen.count < mostElements {
            guard seen.insert(Accessibility.Element(element: element)).inserted else { continue }
            let info = Accessibility.attributes(of: element)
            if let kind = kinds[info.role] ?? (info.subrole == "AXTabButton" ? "tab" : nil) {
                let isText = kind.hasPrefix("text")
                // Scrolled-away controls have no height. Positions aren't checked: Chrome's go stale when its window moves.
                let isShowing = info.frame.height > 0
                let label = label(of: element, info)
                if isShowing, !label.isEmpty || isText, found.count < mostControls {
                    let value = isText && !info.isSecure ? info.value : nil
                    found.append((Control(number: found.count + 1, kind: kind, label: label, value: value, isEnabled: info.isEnabled), element))
                } else {
                    leftOut += 1
                }
                // The text inside a button isn't a control of its own.
                if kind != "menu" && !isText { continue }
            }
            stack += info.children.reversed()
        }
        listed.withLock { $0 = Dictionary(uniqueKeysWithValues: found.map { ($0.control.number, Listed(element: $0.element, label: $0.control.label)) }) }
        return Controls(app: window.app, title: window.title, list: found.map(\.control), leftOut: leftOut)
    }

    /// The name a person would use: its title, its description, or the words inside it.
    private static func label(of element: AXUIElement, _ info: Accessibility.Attributes) -> String {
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

    private static func short(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).shortened(to: 80)
    }

    // MARK: Acting

    /// For asking the user before a click.
    public static func label(of number: Int) -> String? {
        listed.withLock { $0[number]?.label }
    }

    @concurrent
    public static func click(_ number: Int) async throws {
        let control = try find(number)
        let actions = actionNames(control.element)
        let action = actions.contains(kAXPressAction) ? kAXPressAction : actions.contains("AXPick") ? "AXPick" : nil
        guard let action, AXUIElementPerformAction(control.element, action as CFString) == .success else {
            throw ScreenError.cantClick(control.label.isEmpty ? "That control" : control.label)
        }
    }

    /// Replaces what's in a text field. Password fields are refused.
    @concurrent
    public static func type(_ text: String, into number: Int) async throws {
        let control = try find(number)
        let info = Accessibility.attributes(of: control.element)
        let name = control.label.isEmpty ? "that field" : control.label
        guard !info.isSecure else { throw ScreenError.cantType("a password field") }
        AXUIElementSetAttributeValue(control.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard AXUIElementSetAttributeValue(control.element, kAXValueAttribute as CFString, text as CFString) == .success else {
            throw ScreenError.cantType(name)
        }
        // Chrome takes a moment to report the new text, and some web fields accept the call but keep their old text.
        for _ in 0 ..< 10 {
            if let now: String = Accessibility.value(control.element, kAXValueAttribute), sameText(now, text) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ScreenError.cantType(name)
    }

    /// The same letters and digits in the same order. Phone and card fields add their own spaces and dashes.
    static func sameText(_ shown: String, _ typed: String) -> Bool {
        let plain = { (text: String) in text.filter { $0.isLetter || $0.isNumber } }
        return shown == typed || plain(shown) == plain(typed)
    }

    private static func find(_ number: Int) throws -> Listed {
        guard let control = listed.withLock({ $0[number] }),
              // A control that's been removed stops answering.
              Accessibility.value(control.element, kAXRoleAttribute) as String? != nil
        else { throw ScreenError.staleControl }
        return control
    }

    private static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }
}

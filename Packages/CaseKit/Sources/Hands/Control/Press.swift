import AppKit
import ApplicationServices
import Safety

extension Control {
    /// Presses keys in an app, one after another: "tab", "return", "cmd+s". They go to that app only, to
    /// whatever has focus in it, so the user can keep typing elsewhere. A web page takes them only with its app
    /// in front, so it's brought forward first.
    @concurrent
    public static func press(_ combos: [KeyCombo], in app: NSRunningApplication) async throws {
        try checkAllowed(app, window: frontWindowTitle(of: app))
        if focusIsOnWebPage(in: app) { try await bringForward(app) }
        try await pointCursor(atFocusIn: app)
        for combo in combos {
            try await Keys.press(combo, to: app.processIdentifier)
        }
    }

    public enum TypeError: LocalizedError {
        case nothingTakesText(String)
        case password
        case oneLine
        case tab

        public var errorDescription: String? {
            switch self {
            case .nothingTakesText(let app):
                "Nothing that takes text has focus in \(app), so Case didn't type: on a page, letters can be shortcuts. "
                    + "Click the field or box first, then type."
            case .password: "That's a password field. Case doesn't type passwords: the user types it."
            case .oneLine: "That field takes one line. Type it without new lines, or press return with keys if it should go."
            case .tab: "Text can't hold a tab. Press tab with keys instead."
            }
        }
    }

    /// Types text into what has focus in the app, exactly as written, capitals and all. Only into something that
    /// takes text: on a page or a list, letters can be shortcuts, like Gmail's "#" deleting. A new line goes in
    /// as shift+Return, which starts a line without sending in chat apps, and only in a box that holds lines.
    @concurrent
    public static func type(_ text: String, in app: NSRunningApplication) async throws {
        try checkAllowed(app, window: frontWindowTitle(of: app))
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Looked up once, so the checks, the cursor and the typing are all about the same field.
        let focused: AXUIElement? = Accessibility.value(root, kAXFocusedUIElementAttribute)
        let info = focused.map { Accessibility.attributes(of: $0) }
        if info?.isSecure == true { throw TypeError.password }
        guard let focused, let info, focus(of: focused, info) != .other else {
            throw TypeError.nothingTakesText(app.localizedName ?? "the app")
        }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard !text.contains("\t") else { throw TypeError.tab }
        guard lines.count == 1 || info.role == kAXTextAreaRole else { throw TypeError.oneLine }
        if isOnWebPage(focused) { try await bringForward(app) }
        try await pointCursor(atFocused: focused, info, in: app)
        for (index, line) in lines.enumerated() {
            if index > 0 { try await Keys.press(KeyCombo("shift+return")!, to: app.processIdentifier) }
            try await Keys.type(String(line), to: app.processIdentifier)
        }
    }

    /// Whether keys would go to a web page. With nothing focused, a browser's keys go to its page.
    private static func focusIsOnWebPage(in app: NSRunningApplication) -> Bool {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = Accessibility.value(root, kAXFocusedUIElementAttribute) else {
            return Accessibility.isChromium(app)
        }
        return isOnWebPage(focused)
    }

    /// What has focus in the app: a search field, another field that takes text, or something else.
    public static func focus(in app: NSRunningApplication) -> ControlPolicy.Focus {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = Accessibility.value(root, kAXFocusedUIElementAttribute) else { return .other }
        return focus(of: focused, Accessibility.attributes(of: focused))
    }

    /// What kind of thing has focus, from the element and what Accessibility says about it.
    static func focus(of focused: AXUIElement, _ info: Accessibility.Attributes) -> ControlPolicy.Focus {
        guard [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(info.role), !info.isSecure else { return .other }
        return ControlPolicy.isSearchField(subrole: info.subrole, label: label(of: focused, info)) ? .searchField : .textField
    }
}

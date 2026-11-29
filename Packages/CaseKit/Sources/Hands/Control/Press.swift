import AppKit
import ApplicationServices
import Safety

extension Control {
    /// Presses keys in an app, one after another: "tab", "return", "cmd+s". They go to that app only, to
    /// whatever has focus in it, so the user can keep typing elsewhere.
    @concurrent
    public static func press(_ combos: [KeyCombo], in app: NSRunningApplication) async throws {
        try checkAllowed(app, window: frontWindowTitle(of: app))
        for combo in combos {
            try await Keys.press(combo, to: app.processIdentifier)
        }
    }

    /// What has focus in the app: a search field, another field that takes text, or something else.
    public static func focus(in app: NSRunningApplication) -> ControlPolicy.Focus {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused: AXUIElement = Accessibility.value(root, kAXFocusedUIElementAttribute) else { return .other }
        let info = Accessibility.attributes(of: focused)
        guard [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(info.role), !info.isSecure else { return .other }
        return ControlPolicy.isSearchField(subrole: info.subrole, label: label(of: focused, info)) ? .searchField : .textField
    }
}

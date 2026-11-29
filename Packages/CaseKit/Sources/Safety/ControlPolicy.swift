import Foundation

/// What Case may do when it uses an app: which key presses and buttons ask the user first, which it never
/// presses, and which apps it never works in.
public enum ControlPolicy {
    public enum Verdict: Equatable {
        case go
        /// Ask the user first, with this reason.
        case ask(String)
        /// Never, with this reason for Claude.
        case refuse(String)

        public var question: String? {
            if case .ask(let question) = self { question } else { nil }
        }

        public var refusal: String? {
            if case .refuse(let reason) = self { reason } else { nil }
        }
    }

    // MARK: Apps

    /// Where Case could give itself permissions or reach passwords.
    private static let closedApps: [String: String] = [
        "com.apple.Passwords": "Passwords", "com.apple.keychainaccess": "Keychain Access",
    ]
    private static let closedSettings = ["Privacy & Security", "Passwords", "Users & Groups", "Login Password"]

    /// Nil when Case may work in this app and window.
    public static func refusal(app bundleID: String?, window title: String) -> String? {
        if let bundleID, let name = closedApps[bundleID] { return "Case doesn't work in \(name); the user does that themselves." }
        if bundleID == "com.apple.systempreferences", let pane = closedSettings.first(where: title.contains) {
            return "Case doesn't change \(pane) settings; the user does that themselves."
        }
        return nil
    }

    // MARK: Buttons and menu items

    /// System actions Case never presses, wherever they show: the Apple menu, or a dialog's button.
    public static func neverPresses(_ label: String) -> Bool {
        let name = label.trimmingCharacters(in: CharacterSet(charactersIn: "… .")).lowercased()
        // The Apple menu's own "Log Out Riya Sharma…"; a website's "Log out" button asks instead.
        return ["shut down", "restart", "sleep", "lock screen", "force quit"].contains(name)
            || label.hasSuffix("…") && name.wholeMatch(of: /log out .+/) != nil
    }

    public static func check(press label: String) -> Verdict {
        if neverPresses(label) { return .refuse("Case never presses \u{201C}\(label)\u{201D}; the user does that themselves.") }
        return ClickPolicy.asksFirst(label) ? .ask("Click \u{201C}\(label)\u{201D}?") : .go
    }

    /// A click at a spot goes by every name it has: what Claude says is there, and what Accessibility calls it or
    /// the things around it. The strictest answer wins, so a misnamed Send button still asks.
    public static func check(press labels: [String]) -> Verdict {
        let verdicts = labels.filter { !$0.isEmpty }.map { check(press: $0) }
        if let refusal = verdicts.lazy.compactMap(\.refusal).first { return .refuse(refusal) }
        return verdicts.lazy.compactMap(\.question).first.map(Verdict.ask) ?? .go
    }

    // MARK: Menus

    /// Menu items that hand work to other apps (Services) or fill in passwords.
    private static var closedMenus: Regex<Substring> { /(?i)^services$|\bpasswords?\b|\bkeychain\b/ }
    /// Menu items that end or undo work without a button that says so.
    private static var carefulMenus: Regex<Substring> { /(?i)\b(?:quit|close|revert|clear|replace)\b/ }

    /// A path through an app's menus, like ["File", "Export…"]. Every step counts: "Revert To › Last Saved" reverts.
    public static func check(menu path: [String]) -> Verdict {
        if let never = path.first(where: neverPresses) { return .refuse("Case never chooses \u{201C}\(never)\u{201D}; the user does that themselves.") }
        if let closed = path.first(where: { $0.contains(closedMenus) }) {
            return .refuse("Case doesn't use \u{201C}\(closed)\u{201D}; the user does that themselves.")
        }
        let written = path.joined(separator: " \u{203A} ")
        let isCareful = path.contains { ClickPolicy.asksFirst($0) || $0.contains(carefulMenus) }
        return isCareful ? .ask("Choose \(written)?") : .go
    }

    // MARK: Keys

    /// Shortcuts that lock, log out or force quit.
    private static let neverKeys: Set = ["ctrl+cmd+q", "shift+cmd+q", "option+shift+cmd+q", "option+cmd+escape"]
    /// Shortcuts that quit, close or delete.
    private static let carefulKeys: [String: String] = [
        "cmd+q": "Quit the app", "cmd+w": "Close the window or tab", "shift+cmd+w": "Close the window",
        "option+cmd+w": "Close every window", "cmd+delete": "Delete", "shift+cmd+delete": "Empty or delete",
        "option+cmd+delete": "Delete", "cmd+return": "Send",
    ]

    /// What has focus in the app when the keys start.
    public enum Focus: Sendable {
        /// A field that only searches, where Return just runs the search.
        case searchField
        /// Any other place that takes text.
        case textField
        /// A button, a list, the page: where Return and Space press or open things.
        case other
    }

    /// Keys that keep focus where it is, so what's known about it still holds for the next key.
    private static let staysPut: Set = [
        "left", "right", "up", "down", "home", "end", "delete", "forwarddelete",
        "cmd+a", "cmd+c", "cmd+v", "cmd+x", "cmd+z", "shift+cmd+z",
    ]

    /// Keys pressed one after another, each written with its modifiers in the Mac's order (⌃⌥⇧⌘), like "shift+cmd+s".
    /// Return and Space only go ahead without asking while focus is still where it was known to be: Return in a
    /// search field, Space in a text field. After a key like Tab moves focus, either could press a button.
    public static func check(keys combos: [String], focus: Focus) -> Verdict {
        var focusKnown = true
        var verdicts: [Verdict] = []
        for combo in combos {
            verdicts.append(check(key: combo, focus: focusKnown ? focus : .other))
            if !typesCharacter(combo) && !staysPut.contains(combo) { focusKnown = false }
        }
        if let refusal = verdicts.lazy.compactMap(\.refusal).first { return .refuse(refusal) }
        return verdicts.lazy.compactMap(\.question).first.map(Verdict.ask) ?? .go
    }

    /// A key that types something, like "a" or "shift+a", rather than a command or a move.
    private static func typesCharacter(_ combo: String) -> Bool {
        let parts = combo.split(separator: "+", omittingEmptySubsequences: false)
        return parts.last?.count == 1 && parts.dropLast().allSatisfy { $0 == "shift" }
    }

    private static func check(key combo: String, focus: Focus) -> Verdict {
        if neverKeys.contains(combo) { return .refuse("Case never presses \(combo); the user does that themselves.") }
        if let what = carefulKeys[combo] { return .ask("\(what)? (\(combo))") }
        switch combo {
        case "return" where focus != .searchField: return .ask("Press Return? It may submit or send what's there.")
        case _ where combo.hasSuffix("+return"): return .ask("Press \(combo)? It may send what's there.")
        case "space" where focus == .other: return .ask("Press Space? It may press the button that has focus.")
        default: return .go
        }
    }

    /// A field that only searches: marked as one, or named for it ("Search", "Address and search bar").
    public static func isSearchField(subrole: String?, label: String) -> Bool {
        subrole == "AXSearchField" || label.lowercased().contains(/\bsearch\b/)
    }
}

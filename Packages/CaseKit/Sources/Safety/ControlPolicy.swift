import Foundation

public enum ControlPolicy {
    public enum Verdict: Equatable {
        case go
        case ask(String)
        case refuse(String)

        public var question: String? {
            if case .ask(let question) = self { question } else { nil }
        }

        public var refusal: String? {
            if case .refuse(let reason) = self { reason } else { nil }
        }
    }

    // MARK: Apps

    private static let closedApps: [String: String] = [
        "com.apple.Passwords": "Passwords", "com.apple.keychainaccess": "Keychain Access",
    ]
    private static let closedSettings = ["Privacy & Security", "Passwords", "Users & Groups", "Login Password"]

    public static func refusal(app bundleID: String?, window title: String) -> String? {
        if let bundleID, let name = closedApps[bundleID] { return "Case doesn't work in \(name); the user does that themselves." }
        if bundleID == "com.apple.systempreferences", let pane = closedSettings.first(where: title.contains) {
            return "Case doesn't change \(pane) settings; the user does that themselves."
        }
        return nil
    }

    // MARK: Buttons and menu items

    public static func neverPresses(_ label: String) -> Bool {
        let name = label.trimmingCharacters(in: CharacterSet(charactersIn: "… .")).lowercased()
        return ["shut down", "restart", "sleep", "lock screen", "force quit"].contains(name)
            || label.hasSuffix("…") && name.wholeMatch(of: /log out .+/) != nil
    }

    public static func check(press label: String) -> Verdict {
        if neverPresses(label) { return .refuse("Case never presses \u{201C}\(label)\u{201D}; the user does that themselves.") }
        return ClickPolicy.asksFirst(label) ? .ask("Click \u{201C}\(label)\u{201D}?") : .go
    }

    public static func check(press labels: [String]) -> Verdict {
        let verdicts = labels.filter { !$0.isEmpty }.map { check(press: $0) }
        if let refusal = verdicts.lazy.compactMap(\.refusal).first { return .refuse(refusal) }
        return verdicts.lazy.compactMap(\.question).first.map(Verdict.ask) ?? .go
    }

    // MARK: Menus

    private static var closedMenus: Regex<Substring> { /(?i)^services$|\bpasswords?\b|\bkeychain\b/ }
    private static var carefulMenus: Regex<Substring> { /(?i)\b(?:quit|close|revert|clear|replace)\b/ }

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

    private static let neverKeys: Set = ["ctrl+cmd+q", "shift+cmd+q", "option+shift+cmd+q", "option+cmd+escape"]
    private static let carefulKeys: [String: String] = [
        "cmd+q": "Quit the app", "cmd+w": "Close the window or tab", "shift+cmd+w": "Close the window",
        "option+cmd+w": "Close every window", "cmd+delete": "Delete", "shift+cmd+delete": "Empty or delete",
        "option+cmd+delete": "Delete", "cmd+return": "Send",
    ]

    public enum Focus: Sendable {
        case searchField
        case textField
        case other
    }

    private static let staysPut: Set = [
        "left", "right", "up", "down", "home", "end", "delete", "forwarddelete",
        "cmd+a", "cmd+c", "cmd+v", "cmd+x", "cmd+z", "shift+cmd+z",
    ]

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

    public static func isSearchField(subrole: String?, label: String) -> Bool {
        subrole == "AXSearchField" || label.lowercased().contains(/\bsearch\b/)
    }
}

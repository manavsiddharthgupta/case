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
        return ClickPolicy.asksFirst(label) ? .ask(label.trimmingCharacters(in: .whitespaces)) : .go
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
        let isCareful = path.contains { ClickPolicy.asksFirst($0) || $0.contains(carefulMenus) }
        return isCareful ? .ask(path.last ?? "") : .go
    }

    // MARK: Keys

    private static let neverKeys: Set = ["ctrl+cmd+q", "shift+cmd+q", "option+shift+cmd+q", "option+cmd+escape"]
    private static let carefulKeys: [String: String] = [
        "cmd+delete": "Delete", "shift+cmd+delete": "Empty or delete", "option+cmd+delete": "Delete",
    ]

    public enum Focus: Sendable {
        case searchField
        case textField
        case other
    }

    public static func check(keys combos: [String]) -> Verdict {
        if let never = combos.first(where: neverKeys.contains) { return .refuse("Case never presses \(never); the user does that themselves.") }
        return combos.lazy.compactMap { carefulKeys[$0] }.first.map(Verdict.ask) ?? .go
    }

    public static func isSearchField(subrole: String?, label: String) -> Bool {
        subrole == "AXSearchField" || label.lowercased().contains(/\bsearch\b/)
    }
}

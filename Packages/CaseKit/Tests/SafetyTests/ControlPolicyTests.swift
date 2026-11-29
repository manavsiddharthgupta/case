import Safety
import Testing

struct ControlPolicyTests {
    @Test(arguments: ["Shut Down…", "Restart…", "Restart", "Sleep", "Lock Screen", "Force Quit…", "Log Out Riya Sharma…"])
    func systemActionsAreNeverPressed(_ label: String) {
        #expect(ControlPolicy.check(press: label).refusal != nil)
    }

    @Test func aWebsitesLogOutAsksInstead() {
        #expect(ControlPolicy.check(press: "Log out").question != nil)
        #expect(ControlPolicy.check(press: "Log out of all devices").question != nil)
        #expect(ControlPolicy.check(press: "Sign out").question != nil)
        #expect(ControlPolicy.check(press: "Submit application").question != nil)
        #expect(ControlPolicy.check(press: "Next") == .go)
    }

    private func check(_ keys: String, _ focus: ControlPolicy.Focus) -> ControlPolicy.Verdict {
        ControlPolicy.check(keys: keys.split(separator: " ").map(String.init), focus: focus)
    }

    @Test(arguments: ["ctrl+cmd+q", "shift+cmd+q", "option+shift+cmd+q", "option+cmd+escape", "tab ctrl+cmd+q"])
    func lockingAndLoggingOutKeysAreNeverSent(_ keys: String) {
        #expect(check(keys, .textField).refusal != nil)
    }

    @Test(arguments: ["cmd+q", "cmd+w", "shift+cmd+w", "cmd+delete", "shift+cmd+delete", "cmd+return"])
    func quittingClosingDeletingAndSendingAsk(_ keys: String) {
        #expect(check(keys, .searchField).question != nil)
    }

    @Test func aRefusalWinsOverAQuestion() {
        #expect(check("cmd+w ctrl+cmd+q", .other).refusal != nil)
    }

    @Test func returnGoesOnlyInTheSearchFieldItStartedIn() {
        #expect(check("return", .searchField) == .go)
        #expect(check("down down return", .searchField) == .go, "picking a suggestion")
        #expect(check("return", .textField).question != nil)
        #expect(check("return", .other).question != nil)
        #expect(check("tab return", .searchField).question != nil, "Tab moved focus somewhere unknown")
        #expect(check("cmd+l return", .searchField).question != nil)
    }

    @Test(arguments: ["shift+return", "option+return", "ctrl+return"])
    func returnWithAModifierAsks(_ keys: String) {
        #expect(check(keys, .searchField).question != nil, "some apps send with these")
    }

    @Test func spaceGoesOnlyWhileTyping() {
        #expect(check("space", .textField) == .go)
        #expect(check("a space b", .searchField) == .go)
        #expect(check("space", .other).question != nil, "it presses a focused button")
        #expect(check("tab space", .textField).question != nil)
    }

    @Test func everydayKeysGo() {
        #expect(check("tab tab", .other) == .go)
        #expect(check("cmd+s", .other) == .go)
        #expect(check("shift+cmd+n", .other) == .go)
        #expect(check("escape", .other) == .go)
    }

    @Test func searchFieldsAreKnownByRoleOrName() {
        #expect(ControlPolicy.isSearchField(subrole: "AXSearchField", label: "Find"))
        #expect(ControlPolicy.isSearchField(subrole: nil, label: "Address and search bar"))
        #expect(ControlPolicy.isSearchField(subrole: nil, label: "Search"))
        #expect(!ControlPolicy.isSearchField(subrole: nil, label: "Research topic"))
        #expect(!ControlPolicy.isSearchField(subrole: nil, label: "Message"))
    }

    @Test func passwordsAndPermissionsAreOffLimits() {
        #expect(ControlPolicy.refusal(app: "com.apple.Passwords", window: "Passwords") != nil)
        #expect(ControlPolicy.refusal(app: "com.apple.keychainaccess", window: "Keychain Access") != nil)
        #expect(ControlPolicy.refusal(app: "com.apple.systempreferences", window: "Privacy & Security") != nil)
        #expect(ControlPolicy.refusal(app: "com.apple.systempreferences", window: "Wi-Fi") == nil)
        #expect(ControlPolicy.refusal(app: "com.google.Chrome", window: "Passwords - Google Chrome") == nil, "only the Settings app's panes")
    }
}

struct MenuPolicyTests {
    @Test(arguments: [["File", "Export…"], ["View", "Zoom In"], ["File", "Open Recent", "Quarterly plan.md"], ["Edit", "Copy"]])
    func everydayItemsGo(_ path: [String]) {
        #expect(ControlPolicy.check(menu: path) == .go)
    }

    @Test(arguments: [["Chrome", "Quit Google Chrome"], ["File", "Close Window"], ["File", "Revert To", "Last Saved"],
                      ["Edit", "Delete"], ["Finder", "Empty Trash…"], ["History", "Clear Browsing Data…"], ["Message", "Send"]])
    func itemsThatEndOrUndoWorkAsk(_ path: [String]) {
        #expect(ControlPolicy.check(menu: path).question == "Choose \(path.joined(separator: " › "))?")
    }

    @Test(arguments: [["Notes", "Services", "New Terminal at Folder"], ["Edit", "AutoFill", "Passwords…"], ["Chrome", "Log Out Riya…"],
                      ["Window", "Restart…"]])
    func servicesPasswordsAndSystemActionsAreRefused(_ path: [String]) {
        #expect(ControlPolicy.check(menu: path).refusal != nil)
    }
}

/// A click at a spot is checked by every name it has.
struct SpotPolicyTests {
    @Test func theStrictestNameWins() {
        #expect(ControlPolicy.check(press: ["Riya's chat", "Send"]).question != nil, "Claude's name hides a Send button")
        #expect(ControlPolicy.check(press: ["Send", ""]).question != nil)
        #expect(ControlPolicy.check(press: ["Riya's chat", "Shut Down…"]).refusal != nil)
        #expect(ControlPolicy.check(press: ["Riya's chat", ""]) == .go)
    }
}

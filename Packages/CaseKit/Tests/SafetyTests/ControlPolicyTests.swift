import Safety
import Testing

struct ControlPolicyTests {
    @Test(arguments: ["Shut Down…", "Restart…", "Restart", "Sleep", "Lock Screen", "Force Quit…", "Log Out Riya Sharma…"])
    func systemActionsAreNeverPressed(_ label: String) {
        #expect(ControlPolicy.check(press: label).refusal != nil)
    }

    @Test(arguments: ["Send", "Pay ₹1,499", "Purchase", "Place order", "Checkout", "Check out", "Book now", "Subscribe",
                      "Unsubscribe", "Delete", "Remove from cart", "Move to Trash", "Discard draft", "Don’t Save", "Buy now", "Transfer ₹5,000", "Withdraw"])
    func buttonsThatSpendSendOrDeleteAsk(_ label: String) {
        #expect(ControlPolicy.check(press: label).question == label, "the card's title is the button's own words")
    }

    @Test(arguments: ["Next", "Continue", "Accept cookies", "Submit", "Share", "Log out", "Install", "Confirm", "Post", "Ordering info"])
    func everydayButtonsGo(_ label: String) {
        #expect(ControlPolicy.check(press: label) == .go)
    }

    private func check(_ keys: String) -> ControlPolicy.Verdict {
        ControlPolicy.check(keys: keys.split(separator: " ").map(String.init))
    }

    @Test(arguments: ["ctrl+cmd+q", "shift+cmd+q", "option+shift+cmd+q", "option+cmd+escape", "tab ctrl+cmd+q"])
    func lockingAndLoggingOutKeysAreNeverSent(_ keys: String) {
        #expect(check(keys).refusal != nil)
    }

    @Test func deletingShortcutsAsk() {
        #expect(check("cmd+delete").question == "Delete")
        #expect(check("option+cmd+delete").question == "Delete")
        #expect(check("shift+cmd+delete").question == "Empty or delete")
        #expect(check("down cmd+delete").question == "Delete")
    }

    @Test func aRefusalWinsOverAQuestion() {
        #expect(check("cmd+delete ctrl+cmd+q").refusal != nil)
    }

    @Test(arguments: ["return", "tab return", "cmd+return", "shift+return", "space", "cmd+q", "cmd+w", "shift+cmd+w",
                      "tab tab", "cmd+s", "shift+cmd+n", "escape", "delete"])
    func everydayKeysGo(_ keys: String) {
        #expect(check(keys) == .go)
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
        #expect(ControlPolicy.check(menu: path).question == path.last, "the card's title is the item's own name")
    }

    @Test(arguments: [["Notes", "Services", "New Terminal at Folder"], ["Edit", "AutoFill", "Passwords…"], ["Chrome", "Log Out Riya…"],
                      ["Window", "Restart…"]])
    func servicesPasswordsAndSystemActionsAreRefused(_ path: [String]) {
        #expect(ControlPolicy.check(menu: path).refusal != nil)
    }
}

struct SpotPolicyTests {
    @Test func theStrictestNameWins() {
        #expect(ControlPolicy.check(press: ["Riya's chat", "Send"]).question != nil, "Claude's name hides a Send button")
        #expect(ControlPolicy.check(press: ["Send", ""]).question != nil)
        #expect(ControlPolicy.check(press: ["Riya's chat", "Shut Down…"]).refusal != nil)
        #expect(ControlPolicy.check(press: ["Riya's chat", ""]) == .go)
    }
}

struct RiskyWordEdgeTests {
    @Test(arguments: ["BUY NOW", "buy", "Buy Now →", "Pay ₹1,499 ›", "Send…", "Withdraw ₹2,000", "Transfer to Priya",
                      "Pay with PayPal", "Pay later", "1-Click Buy", "Buy now, ₹999", "Delete?", "(Remove)", "Order now!",
                      "Check out", "CHECKOUT", "Book a table", "Subscribe – ₹199/month", "Unsubscribe from this list",
                      "Move to Trash", "Discard changes", "Send\nmessage", "Order-by date"])
    func capitalsPunctuationAndPricesStillAsk(_ label: String) {
        #expect(ClickPolicy.asksFirst(label))
    }

    @Test(arguments: ["Don't Save", "Don’t Save", "DON'T SAVE", "don't save", "Dont Save", "Don't Save…", "Close Without Saving? Don't Save"])
    func everyWayOfWritingDontSaveAsks(_ label: String) {
        #expect(ClickPolicy.asksFirst(label))
    }

    @Test(arguments: ["Save", "Save As…", "Buyer protection", "Sender details", "Payment history", "Payout settings", "PayPal",
                      "Repay", "Ordered items", "Bookmarks", "Transferable", "Withdrawal history", "Trashcan", "Removal policy",
                      "Deleted items", "Subscriber count", "Bought it"])
    func aWordInsideAnotherWordDoesNotAsk(_ label: String) {
        #expect(!ClickPolicy.asksFirst(label), "\(label)")
    }

    @Test(arguments: ["Your Orders", "Bookings", "Complete booking", "Orders", "Sending…", "Deleting"])
    func otherFormsOfAWordDoNotAsk(_ label: String) {
        #expect(!ClickPolicy.asksFirst(label), "only the exact words ask, so a tab like Your Orders doesn't")
    }

    @Test(arguments: ["", " ", "…", "₹1,499", "→"])
    func emptyOrSymbolOnlyLabelsDoNotAsk(_ label: String) {
        #expect(!ClickPolicy.asksFirst(label))
    }

    @Test func theCardTitleIsTheButtonsWordsTrimmed() {
        #expect(ControlPolicy.check(press: "  Buy now  ").question == "Buy now")
        #expect(ControlPolicy.check(press: "Transfer ₹5,000").question == "Transfer ₹5,000")
    }

    @Test func aSpotAsksWhenEitherNameIsRiskyAndShowsTheScreensWords() {
        #expect(ControlPolicy.check(press: ["Buy now", "Amazon's buy box"]).question == "Buy now", "the button's own words come first")
        #expect(ControlPolicy.check(press: ["", "Withdraw button"]).question == "Withdraw button", "Case's name when the button has none")
        #expect(ControlPolicy.check(press: ["Continue", "the pay button"]).question == "the pay button", "Case's name still catches a hidden pay")
        #expect(ControlPolicy.check(press: ["Chats", "Priya's chat"]) == .go)
    }

    @Test(arguments: [["Store", "Buy Album…"], ["Account", "Transfer Ownership…"], ["File", "Don't Save"], ["Edit", "Delete"]])
    func menuItemsWithTheWordsAsk(_ path: [String]) {
        #expect(ControlPolicy.check(menu: path).question == path.last)
    }

    @Test func aSystemActionIsRefusedEvenWithARiskyWord() {
        #expect(ControlPolicy.check(press: ["Buy now", "Shut Down…"]).refusal != nil)
    }
}

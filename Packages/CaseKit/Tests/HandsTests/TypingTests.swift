@testable import Hands
import Testing

/// Whether a field really took what Case typed into it.
struct TypingTests {
    @Test(arguments: [
        ("Riya Test Sharma", "Riya Test Sharma"),
        ("+91 98765-43210", "+91 98765 43210"),
        ("(415) 555-0132", "4155550132"),
        ("4111 1111 1111 1111", "4111111111111111"),
    ])
    func aFieldThatShowsTheTextItsOwnWayTookIt(_ shown: String, _ typed: String) {
        #expect(ScreenControl.sameText(shown, typed))
    }

    @Test(arguments: [("", "Riya"), ("Riy", "Riya"), ("Old text", "New text"), ("54321", "12345")])
    func aFieldThatKeptOtherTextDidNot(_ shown: String, _ typed: String) {
        #expect(!ScreenControl.sameText(shown, typed))
    }
}

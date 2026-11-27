@testable import Hands
@testable import Tools
import Testing

struct ScreenToolsTests {
    private func control(_ number: Int, _ kind: String, _ label: String, value: String? = nil, enabled: Bool = true) -> ScreenControl.Control {
        ScreenControl.Control(number: number, kind: kind, label: label, value: value, isEnabled: enabled)
    }

    @Test func listsControlsWithNumbers() {
        let controls = ScreenControl.Controls(app: "Mail", title: "Inbox", list: [
            control(1, "button", "Compose"),
            control(2, "text field", "Search", value: ""),
            control(3, "text field", "To", value: "priya@example.com"),
            control(4, "button", "Send", enabled: false),
        ], leftOut: 0)
        #expect(ScreenTools.describe(controls) == """
            Mail: Inbox
            [1] button “Compose”
            [2] text field “Search” (empty)
            [3] text field “To” = “priya@example.com”
            [4] button “Send” (dimmed)
            """)
    }

    @Test func saysWhatWasLeftOut() {
        let controls = ScreenControl.Controls(app: "Finder", title: "", list: [control(1, "button", "Back")], leftOut: 12)
        #expect(ScreenTools.describe(controls).hasSuffix("(12 more out of view; scrolled-away controls aren't listed.)"))
        #expect(ScreenTools.describe(controls).hasPrefix("Finder\n"))
    }

    @Test func emptyWindow() {
        let controls = ScreenControl.Controls(app: "Preview", title: "scan.pdf", list: [], leftOut: 0)
        #expect(ScreenTools.describe(controls) == "Preview: scan.pdf\nNo controls are showing.")
    }
}

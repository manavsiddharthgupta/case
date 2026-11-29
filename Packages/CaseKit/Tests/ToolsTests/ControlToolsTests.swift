@testable import Hands
@testable import Tools
import Testing

struct ControlToolsTests {
    private func item(_ number: Int, _ kind: String, _ label: String, value: String? = nil, on: Bool? = nil,
                      enabled: Bool = true, outOfView: Bool = false) -> Control.Item {
        Control.Item(number: number, kind: kind, label: label, value: value, isOn: on, isEnabled: enabled, isOutOfView: outOfView)
    }

    @Test func listsControlsWithNumbers() {
        let listing = Control.Listing(app: "Mail", title: "Inbox", items: [
            item(1, "button", "Compose"),
            item(2, "text field", "Search", value: ""),
            item(3, "text field", "To", value: "priya@example.com"),
            item(4, "button", "Send", enabled: false),
        ], leftOut: 0)
        #expect(ControlTools.describe(listing) == """
            Mail: Inbox
            [1] button “Compose”
            [2] text field “Search” (empty)
            [3] text field “To” = “priya@example.com”
            [4] button “Send” (dimmed)
            """)
    }

    @Test func formsShowEveryKindOfField() {
        let listing = Control.Listing(app: "Google Chrome", title: "Job application", items: [
            item(1, "dropdown", "Country", value: "India"),
            item(2, "date", "Date of birth", value: "1995-04-12"),
            item(3, "date", "Start date", value: ""),
            item(4, "option", "Email", on: true),
            item(5, "option", "Phone", on: false),
            item(6, "checkbox", "I agree to the terms", on: false, outOfView: true),
            item(7, "button", "Submit application", outOfView: true),
        ], leftOut: 0)
        #expect(ControlTools.describe(listing) == """
            Google Chrome: Job application
            [1] dropdown “Country” = “India”
            [2] date “Date of birth” = “1995-04-12”
            [3] date “Start date” (empty)
            [4] option “Email” (chosen)
            [5] option “Phone” (not chosen)
            [6] checkbox “I agree to the terms” (not ticked) (out of view)
            [7] button “Submit application” (out of view)
            """)
    }

    @Test func saysWhatWasLeftOut() {
        let listing = Control.Listing(app: "Finder", title: "", items: [item(1, "button", "Back")], leftOut: 12)
        #expect(ControlTools.describe(listing).hasSuffix("(12 more left out: past the limit, or with no name.)"))
        #expect(ControlTools.describe(listing).hasPrefix("Finder\n"))
    }

    @Test func emptyWindow() {
        let listing = Control.Listing(app: "Preview", title: "scan.pdf", items: [], leftOut: 0)
        #expect(ControlTools.describe(listing) == "Preview: scan.pdf\nNo controls are showing.")
    }
}

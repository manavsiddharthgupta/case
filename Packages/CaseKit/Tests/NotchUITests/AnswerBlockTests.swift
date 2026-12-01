@testable import NotchUI
import Testing

/// An answer's markdown, split into what the notch draws: paragraphs, lists and drafts to send.
struct AnswerBlockTests {
    private typealias Item = AnswerBlock.Item

    @Test func paragraphsStayApart() {
        #expect(AnswerBlock.blocks("One.\nStill one.\n\nTwo.") == [.paragraph("One.\nStill one."), .paragraph("Two.")])
    }

    @Test func bulletsOfAnyKindBecomeOneList() {
        #expect(AnswerBlock.blocks("Left:\n- A\n* B\n• C") == [
            .paragraph("Left:"),
            .list([Item(marker: "•", text: "A", level: 0), Item(marker: "•", text: "B", level: 0), Item(marker: "•", text: "C", level: 0)]),
        ])
    }

    @Test func numbersKeepTheirNumber() {
        #expect(AnswerBlock.blocks("1. Open it\n2) Save") == [.list([Item(marker: "1.", text: "Open it", level: 0), Item(marker: "2)", text: "Save", level: 0)])])
    }

    @Test func indentedItemsSitUnderTheirParent() {
        #expect(AnswerBlock.blocks("- A\n  - a") == [.list([Item(marker: "•", text: "A", level: 0), Item(marker: "•", text: "a", level: 1)])])
    }

    @Test func aWrappedItemContinues() {
        #expect(AnswerBlock.blocks("- Starts here\n  and goes on") == [.list([Item(marker: "•", text: "Starts here and goes on", level: 0)])])
    }

    @Test func aQuoteIsADraftOfItsOwn() {
        #expect(AnswerBlock.blocks("Send this:\n\n> Hi,\n>\n> See you at 6.\n\nWant it shorter?") == [
            .paragraph("Send this:"), .quote("Hi,\n\nSee you at 6."), .paragraph("Want it shorter?"),
        ])
    }

    @Test func aHeadingReadsAsABoldLine() {
        #expect(AnswerBlock.blocks("## Today\nAll done.") == [.paragraph("**Today**"), .paragraph("All done.")])
    }

    @Test func boldAndDashesInsideALineStayText() {
        #expect(AnswerBlock.blocks("**Paid:** ₹649 - due Friday") == [.paragraph("**Paid:** ₹649 - due Friday")])
    }

    @Test func copyLeavesOutTheMarkdown() {
        #expect(AnswerText.plain("Theek hai, **kal** milte hain") == "Theek hai, kal milte hain")
    }

    @Test func codeKeepsItsLinesAsWritten() {
        #expect(AnswerBlock.blocks("Run:\n\n```bash\npython3 -m venv .venv\n- not a list\n```\nThen go.") == [
            .paragraph("Run:"), .code("python3 -m venv .venv\n- not a list"), .paragraph("Then go."),
        ])
    }

    @Test func codeStillComingShowsSoFar() {
        #expect(AnswerBlock.blocks("```\nls") == [.code("ls")])
    }
}

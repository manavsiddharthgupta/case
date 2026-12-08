@testable import NotchUI
import Testing

struct CopyAnswerTests {
    @Test func theWholeAnswerIsCopiedNotOneParagraph() {
        let answer = "Herdr is in **full screen**.\n\nPress `⌃⌘F` in Herdr.\n\n- Left: Herdr\n- Right: Chrome"
        #expect(AnswerText.copyable(answer) == "Herdr is in full screen.\n\nPress ⌃⌘F in Herdr.\n\n• Left: Herdr\n• Right: Chrome")
    }

    @Test func codeIsCopiedAsWritten() {
        let answer = "Run this:\n```\ngit pull --ff-only\n  **not bold**\n```"
        #expect(AnswerText.copyable(answer) == "Run this:\n\ngit pull --ff-only\n  **not bold**")
    }

    @Test func nestedItemsKeepTheirIndent() {
        #expect(AnswerText.copyable("1. Open it\n  - then save") == "1. Open it\n  • then save")
    }
}

struct SelectableAnswerTests {
    @Test func paragraphsAndListsBecomeOneSelectableRun() {
        let blocks = AnswerBlock.blocks("Intro.\n\n- A\n- B\n\nAfter.")
        #expect(AnswerText.pieces(blocks) == [.text(blocks)])
    }

    @Test func cardsSplitTheRunButKeepTheirPlace() {
        let pieces = AnswerText.pieces(AnswerBlock.blocks("Draft:\n> Hi Riya\n\nSend it?"))
        #expect(pieces == [.text([.paragraph("Draft:")]), .card(.quote("Hi Riya")), .text([.paragraph("Send it?")])])
    }

    @Test func theSelectableTextReadsLikeTheAnswer() {
        let text = AnswerText.selectable(AnswerBlock.blocks("Herdr is **full screen**.\nStill one.\n\n1. Exit it\n2. Split"))
        #expect(text.string == "Herdr is full screen.\u{2028}Still one.\n1.\tExit it\n2.\tSplit")
    }
}

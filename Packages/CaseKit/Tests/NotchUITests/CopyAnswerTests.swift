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

@testable import NotchUI
import Testing

/// However an answer arrives, the notch shows its paragraphs one empty line apart and nothing empty below.
struct AnswerSpacingViewTests {
    @Test func rowsOfEmptyLinesBecomeOne() {
        #expect(AnswerView.spaced("I'm typing Hampi." + String(repeating: "\n", count: 20) + "Vijayanagara built it.")
            == "I'm typing Hampi.\n\nVijayanagara built it.")
    }

    @Test func emptyLinesWithSpacesCountToo() {
        #expect(AnswerView.spaced("One.\n  \n \n\nTwo.") == "One.\n\nTwo.")
    }

    @Test func oneEmptyLineAndSingleBreaksStay() {
        #expect(AnswerView.spaced("One.\n\nTwo.\nThree.") == "One.\n\nTwo.\nThree.")
    }

    @Test func nothingEmptyAtTheEndOrStart() {
        #expect(AnswerView.spaced("\n\nLooking now.\n\n\n") == "Looking now.")
    }
}

/// A long answer's whole notch is 30% of the screen, and still shows a few lines however tight it gets.
struct LongestAnswerTests {
    @Test func thirtyPercentOfTheScreen() {
        // 1000 × 0.30 = 300: less the notch (32), the spacing (42), a one-line question (16) and the hint (18).
        #expect(Theme.longestAnswer(screenHeight: 1000, notchHeight: 32, besides: 16 + 18) == 192)
    }

    @Test func aLongQuestionLeavesTheAnswerLess() {
        #expect(Theme.longestAnswer(screenHeight: 1000, notchHeight: 32, besides: 48 + 18) == 160)
    }

    @Test func neverUnderThreeLines() {
        #expect(Theme.longestAnswer(screenHeight: 600, notchHeight: 24, besides: 48 + 90) == 54, "three lines of 18")
    }
}

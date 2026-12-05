@testable import NotchUI
import Testing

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

struct LongestAnswerTests {
    @Test func thirtyPercentOfTheScreen() {
        #expect(Theme.longestAnswer(screenHeight: 1000, notchHeight: 32, besides: 16 + 18) == 192)
    }

    @Test func aLongQuestionLeavesTheAnswerLess() {
        #expect(Theme.longestAnswer(screenHeight: 1000, notchHeight: 32, besides: 48 + 18) == 160)
    }

    @Test func neverUnderThreeLines() {
        #expect(Theme.longestAnswer(screenHeight: 600, notchHeight: 24, besides: 48 + 90) == 54, "three lines of 18")
    }
}

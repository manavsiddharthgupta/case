import CaseCore
import Foundation
@testable import Hands
import Testing

struct ChromeTests {
    /// What Chrome answers: one list per window.
    private let answer: JSON = [
        "id": ["11", "22", "33"],
        "mode": ["normal", "incognito", "normal"],
        "active": [2, 1, 1],
        "tabID": [["1", "2"], ["3"], [4]],
        "title": [["Inbox", "Docs"], ["Secret"], ["Moth To A Flame"]],
        "url": [["https://mail.google.com/", "https://docs.google.com/"], ["https://private.example/"], ["https://www.youtube.com/watch"]],
    ]

    @Test func readsEachTabAndSkipsIncognito() {
        let tabs = Chrome.tabs(from: answer)
        #expect(tabs.map(\.title) == ["Inbox", "Docs", "Moth To A Flame"])
        #expect(tabs.map(\.window) == ["11", "11", "33"])
        #expect(tabs.map(\.isActive) == [false, true, true])
        // Some Chrome versions give ids as numbers.
        #expect(tabs.last?.id == "4")
    }

    @Test func noWindowsMeansNoTabs() {
        #expect(Chrome.tabs(from: ["id": [], "mode": [], "active": [], "tabID": [], "title": [], "url": []]).isEmpty)
    }
}

struct WindowTextTests {
    private func piece(_ text: String, block: Int, y: CGFloat = 0, x: CGFloat = 0, width: CGFloat = 40, height: CGFloat = 16) -> WindowText.Piece {
        WindowText.Piece(text: text, block: block, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    @Test func aParagraphWithALinkStaysOneLine() {
        let pieces = [piece("Used for testing ", block: 1), piece("ductile", block: 1, height: 0), piece(" materials.", block: 1)]
        #expect(WindowText.joined(pieces, isWeb: true) == "Used for testing ductile materials.")
    }

    @Test func newBlocksStartNewLines() {
        let pieces = [piece("Types of notches", block: 1, y: 0), piece("The type of notch…", block: 2, y: 40)]
        #expect(WindowText.joined(pieces, isWeb: true) == "Types of notches\nThe type of notch…")
    }

    @Test func blocksSideBySideShareALine() {
        let pieces = [piece("Article", block: 1, x: 0), piece("Talk", block: 2, x: 60)]
        #expect(WindowText.joined(pieces, isWeb: true) == "Article Talk")
    }

    @Test func textScrolledOutOfViewDoesNotMerge() {
        // Off-screen text has no height, so its position can't say two blocks share a line.
        let pieces = [piece("See also", block: 1, height: 0), piece("Charpy impact test", block: 2, height: 0)]
        #expect(WindowText.joined(pieces, isWeb: true) == "See also\nCharpy impact test")
    }

    @Test func footnoteMarksJoinTheirSentence() {
        let pieces = [piece("most widely used.", block: 1), piece("[", block: 2, height: 0), piece("2", block: 3, height: 0), piece("]", block: 4, height: 0)]
        #expect(WindowText.joined(pieces, isWeb: true) == "most widely used.[2]")
    }

    @Test func labelsInAnAppGetASpace() {
        let pieces = [piece("Manav", block: 1), piece("10:42 AM", block: 1)]
        #expect(WindowText.joined(pieces, isWeb: false) == "Manav 10:42 AM")
    }

    @Test func tidyDropsObjectMarksAndBlankRuns() {
        #expect(WindowText.tidy("  Title \u{FFFC}\n\n\n\nBody  ") == "Title\n\nBody")
    }
}

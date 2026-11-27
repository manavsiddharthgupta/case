import Foundation
@testable import NotchUI
import Testing

struct FileMentionsTests {
    private let resume = FileRef(url: URL(filePath: "/Users/me/Downloads/Manav_Gupta.pdf"), folder: "Downloads")

    private func lookUp(_ path: String) -> FileRef? {
        path == "~/Downloads/Manav_Gupta.pdf" ? resume : nil
    }

    @Test func pathsBecomeNamesAndCards() {
        let mentions = FileMentions("Found it: `~/Downloads/Manav_Gupta.pdf`, from 25 Nov.", lookUp: lookUp)
        #expect(mentions.text == #"Found it: Manav\_Gupta.pdf, from 25 Nov."#)
        #expect(mentions.files == [resume])
    }

    @Test func otherCodeStaysAndRepeatsShowOneCard() {
        let mentions = FileMentions("Run `npm test`. `~/Downloads/Manav_Gupta.pdf` again: `~/Downloads/Manav_Gupta.pdf`", lookUp: lookUp)
        #expect(mentions.text.hasPrefix("Run `npm test`."))
        #expect(mentions.files.count == 1)
    }

    @Test func halfWrittenPathsAreLeftAlone() {
        #expect(FileMentions("Found `~/Down", lookUp: lookUp).text == "Found `~/Down")
    }
}

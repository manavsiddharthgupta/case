import Foundation
@testable import NotchUI
import Testing

struct FileMentionsTests {
    private let resume = FileRef(url: URL(filePath: "/Users/me/Downloads/Manav_Gupta.pdf"), folder: "Downloads")

    private func lookUp(_ path: String) -> FileLookup {
        switch path {
        case "~/Downloads/Manav_Gupta.pdf": .found(resume)
        case "~/Downloads/Old_plan.docx": .missing("Old_plan.docx")
        default: .notAFile
        }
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

    @Test func aMissingFileIsJustItsNameWithNoCard() {
        let mentions = FileMentions("It was `~/Downloads/Old_plan.docx`.", lookUp: lookUp)
        #expect(mentions.text == #"It was Old\_plan.docx."#)
        #expect(mentions.files.isEmpty)
    }

    @Test func aLongNameIsShortenedInTheSentence() {
        let name = "Rental_Agreement_Koramangala_Flat_4B_Signed_Final_Version_2026_November_Copy.pdf"
        #expect(FileMentions.short(name) == "Rental_Agreement_Korama\u{2060}…\u{2060}ber_Copy.pdf")
        #expect(FileMentions.short(name).count == 38, "36 letters and two word joiners")
        #expect(FileMentions.short("Lease.pdf") == "Lease.pdf")
    }

    @Test func aLineThatOnlyPointsToAFileIsJustItsCard() {
        for line in ["`~/Downloads/Manav_Gupta.pdf`", "Source: `~/Downloads/Manav_Gupta.pdf`", "- `~/Downloads/Manav_Gupta.pdf`.",
                     "Saved to: `~/Downloads/Manav_Gupta.pdf`"] {
            let mentions = FileMentions("Your resume, updated in June.\n\n" + line, lookUp: lookUp)
            #expect(AnswerView.spaced(mentions.text) == "Your resume, updated in June.", "\(line)")
            #expect(mentions.files == [resume])
        }
    }

    @Test func aLineThatSaysMoreKeepsItsWords() {
        let mentions = FileMentions("It's here: `~/Downloads/Manav_Gupta.pdf`", lookUp: lookUp)
        #expect(mentions.text == #"It's here: Manav\_Gupta.pdf"#)
        let longer = FileMentions("The newest one is `~/Downloads/Manav_Gupta.pdf`", lookUp: lookUp)
        #expect(longer.text.contains("The newest one is"))
    }

    @Test func aLineWithAMissingFileOrCodeStays() {
        #expect(FileMentions("`~/Downloads/Old_plan.docx`", lookUp: lookUp).text == #"Old\_plan.docx"#)
        #expect(FileMentions("`npm test`", lookUp: lookUp).text == "`npm test`")
    }

    @Test func halfWrittenPathsAreLeftAlone() {
        #expect(FileMentions("Found `~/Down", lookUp: lookUp).text == "Found `~/Down")
    }
}

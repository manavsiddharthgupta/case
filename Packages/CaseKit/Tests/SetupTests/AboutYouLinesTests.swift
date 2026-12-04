import Foundation
@testable import Setup
import Testing

/// What Case knows about the user, as the window's lines: read from what onboarding saved, and saved back.
struct AboutYouLinesTests {
    private let url = FileManager.default.temporaryDirectory.appending(path: "about-\(UUID().uuidString).md")

    @Test func listMarkersAndBlankLinesGo() {
        let text = "- The user is Manav\n\n* Speaks Hindi\r\n• Works at 3S\n1. First\n2) Second\n   indented  \n-not a marker"
        #expect(AboutYou.lines(in: text) == ["The user is Manav", "Speaks Hindi", "Works at 3S", "First", "Second", "indented", "-not a marker"])
    }

    @Test func nothingSavedIsNoLines() {
        #expect(AboutYou.lines(in: nil).isEmpty)
        #expect(AboutYou.lines(in: "\n \n").isEmpty)
        #expect(AboutYou(url: url).lines.isEmpty)
    }

    @Test func linesSaveAndComeBackTheSame() {
        let about = AboutYou(url: url)
        about.save(lines: ["Calls them Manav", "  Devansh is a friend  ", ""])
        #expect(about.lines == ["Calls them Manav", "Devansh is a friend"])
        #expect(about.text == "- Calls them Manav\n- Devansh is a friend")
    }

    @Test func aLineWithNewlinesInItStaysOneLine() {
        let about = AboutYou(url: url)
        about.save(lines: ["Works at 3S\non Case\n\nand PMS"])
        #expect(about.lines == ["Works at 3S on Case and PMS"])
    }

    @Test func removingEveryLineLeavesNothing() {
        let about = AboutYou(url: url)
        about.save(lines: ["Something"])
        about.save(lines: [])
        #expect(about.text == nil)
        #expect(about.lines.isEmpty)
    }

    @Test func aPasswordTypedInIsHidden() {
        let about = AboutYou(url: url)
        about.save(lines: ["Password - Reactdev6"])
        #expect(about.text?.contains("Reactdev6") == false)
    }

    @Test func tooMuchIsCutToWhatFitsInEveryChat() {
        let about = AboutYou(url: url)
        about.save(lines: (0..<300).map { "Line number \($0) about the user" })
        #expect((about.text?.count ?? 0) <= AboutYou.longest)
    }
}

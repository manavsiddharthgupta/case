import Foundation
@testable import Hands
import Testing

struct MessageTextTests {
    /// Messages stores words the same way: an NSAttributedString in the old typedstream archive.
    private func archived(_ text: String) -> Data {
        NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))
    }

    @Test(arguments: [
        "On my way",
        "Running 10 min late 🙏 see you at Café Mocha",
        String(repeating: "long message ", count: 40), // over 127 bytes: a two-byte length
        String(repeating: "x", count: 70_000), // over 65535 bytes: a four-byte length
    ])
    func readsTheWordsBack(_ text: String) {
        #expect(MessageText.plain(fromArchive: archived(text)) == text)
    }

    @Test func junkGivesNothing() {
        #expect(MessageText.plain(fromArchive: Data("not an archive".utf8)) == nil)
        #expect(MessageText.plain(fromArchive: Data()) == nil)
    }

    @Test func storedDates() {
        // 1 Jan 2026 00:00 UTC, as newer Messages (nanoseconds) and older Messages (seconds) store it.
        let date = Date(timeIntervalSince1970: 1_767_225_600)
        let seconds = Int64(date.timeIntervalSinceReferenceDate)
        #expect(Messages.date(fromStored: seconds * 1_000_000_000) == date)
        #expect(Messages.date(fromStored: seconds) == date)
    }
}

struct PeopleTests {
    private let people = People(everyone: [
        .init(name: "Priya Sharma", nickname: "", addresses: ["+91 98765 43210", "priya@example.com"]),
        .init(name: "Priya Nair", nickname: "", addresses: ["+91 99999 00000"]),
        .init(name: "Sunita Gupta", nickname: "Mom", addresses: ["098111-22233"]),
    ])

    @Test func theSameNumberWrittenDifferentlyMatches() {
        #expect(People.key("+91 98765 43210") == People.key("09876543210"))
        #expect(People.key("Priya@Example.com ") == "priya@example.com")
        #expect(people.name(for: "+919876543210") == "Priya Sharma")
        #expect(people.name(for: "PRIYA@example.com") == "Priya Sharma")
        #expect(people.name(for: "+1 555 0100") == nil)
    }

    @Test func findsPeopleByNameOrNickname() {
        #expect(people.matching("priya").map(\.name) == ["Priya Sharma", "Priya Nair"])
        #expect(people.matching("Priya Sharma").map(\.name) == ["Priya Sharma"])
        #expect(people.matching("mom").map(\.name) == ["Sunita Gupta"])
        #expect(people.matching("Rahul").isEmpty)
    }

    @Test(arguments: [("+91 98765 43210", true), ("someone@icloud.com", true), ("Mom", false), ("Flat 302", false)])
    func tellsAddressesFromNames(_ text: String, _ isAddress: Bool) {
        #expect(People.isAddress(text) == isAddress)
    }
}

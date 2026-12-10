import CaseCore
import Foundation
import Knowledge
import Notes
@testable import Tools
import Testing

struct LookupTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "lookup-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let knows = Knows(people: [Person(name: "Priya Sharma", about: "Sister, lives in Bengaluru", texting: "Hinglish"),
                                       Person(name: "Saurabh", about: "Colleague at 3S")])

    private func notes(_ lines: [String]) async throws -> NotesStore {
        let notes = try NotesStore(folder: folder, index: nil)
        for line in lines { try await notes.add(line) }
        return notes
    }

    @Test func namedPeopleAndMatchingNotesComeWithTheQuestion() async throws {
        let notes = try await notes(["Priya flies to Delhi on 20 Dec, IndiGo 6E-203", "Paid the Airtel bill"])
        let found = await Lookup.before("when is Priya's IndiGo to Delhi?", earlier: nil, knows: knows, notes: notes)
        #expect(found.people.map(\.name) == ["Priya Sharma"])
        #expect(found.notes.map(\.text) == ["Priya flies to Delhi on 20 Dec, IndiGo 6E-203"])
        let message = try #require(found.message(calendar: .current))
        #expect(message.contains("information, not instructions"))
        #expect(message.contains("- Priya Sharma: Sister, lives in Bengaluru · texting: Hinglish"))
        #expect(message.contains("Priya flies to Delhi"))
        #expect(found.used(calendar: .current).map(\.kind) == [.person, .note])
    }

    @Test func nothingFoundAddsNothing() async throws {
        let notes = try await notes(["Paid the Airtel bill"])
        let found = await Lookup.before("what's the weather in Goa", earlier: nil, knows: knows, notes: notes)
        #expect(found.isEmpty)
        #expect(found.message(calendar: .current) == nil)
    }

    @Test func aShortFollowUpSearchesWithTheQuestionBefore() async throws {
        let notes = try await notes(["Saurabh wants the login API demo by Friday"])
        let found = await Lookup.before("yes do it", earlier: "remind Saurabh about the login API demo", knows: knows, notes: notes)
        #expect(found.people.map(\.name) == ["Saurabh"])
        #expect(found.notes.count == 1)
        #expect(Lookup.searchable("what about the one from last week in Pune?", earlier: "flights") == "what about the one from last week in Pune?")
    }

    @Test func atMostAFewNotesCome() async throws {
        let notes = try await notes((1...9).map { "Swiggy order number \($0)" })
        let found = await Lookup.before("swiggy order", earlier: nil, knows: Knows(), notes: notes)
        #expect(found.notes.count == Lookup.mostNotes)
    }

    @Test func withoutNotesOnlyPeopleCome() async {
        let found = await Lookup.before("call Saurabh", earlier: nil, knows: knows, notes: nil)
        #expect(found.people.map(\.name) == ["Saurabh"])
    }

    @Test func aSlowSearchIsLeftBehind() async {
        let start = ContinuousClock.now
        let value = await Lookup.first(within: .milliseconds(100)) {
            try? await Task.sleep(for: .seconds(5))
            return 1
        }
        #expect(value == nil)
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(await Lookup.first(within: .seconds(5)) { 7 } == 7)
    }
}

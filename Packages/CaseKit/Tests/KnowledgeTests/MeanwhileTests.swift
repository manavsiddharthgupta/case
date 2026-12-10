import Foundation
@testable import Knowledge
import Testing

struct MeanwhileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "meanwhile-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var store: KnowsStore { KnowsStore(folder: folder) }

    private func reply(_ people: [(String, String)]) -> String {
        let items = people.map { #"{"name": "\#($0.0)", "note": "\#($0.1)"}"# }
        return #"{"people": [\#(items.joined(separator: ", "))]}"#
    }

    private func addChess(_ knows: Knows) async throws -> KnowsChange.Asked {
        let note = (knows.person("priya")?.note ?? "") + " Likes chess."
        return try await PeopleChange.ask("Priya likes chess", knowing: knows) { _, _ in reply([("Priya", note)]) }
    }

    @Test func anEditAfterTheLearnerChangedThePersonKeepsBoth() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister.")]))
        var asked = 0
        let (from, to) = try await store.change { knows in
            asked += 1
            if asked == 1 { store.update { $0.people[0].note = "Sister. Moved to Pune." } }
            return try await addChess(knows)
        }
        #expect(asked == 2, "the edit is asked again with what's saved now")
        #expect(to.person("priya")?.note == "Sister. Moved to Pune. Likes chess.")
        #expect(from.person("priya")?.note == "Sister. Moved to Pune.")
        #expect(store.load() == to)
    }

    @Test func anEditIsNotAskedAgainWhenSomeoneElseChanged() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister."), Person(name: "Saurabh", note: "Colleague.")]))
        var asked = 0
        let (_, to) = try await store.change { knows in
            asked += 1
            store.update { $0.people[1].note = "Colleague at 3S." }
            return try await addChess(knows)
        }
        #expect(asked == 1)
        #expect(to.person("priya")?.note == "Sister. Likes chess.")
        #expect(to.person("saurabh")?.note == "Colleague at 3S.", "what the learner saved about someone else stays")
    }

    @Test func anEditGivesUpWhenThePersonKeepsChanging() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister.")]))
        var asked = 0
        await #expect(throws: KnowsChange.Failure.changedMeanwhile) {
            _ = try await store.change { knows in
                asked += 1
                store.update { $0.people[0].note = "Sister. Fact \(asked)." }
                return try await addChess(knows)
            }
        }
        #expect(asked == 3)
        #expect(store.load().person("priya")?.note == "Sister. Fact 3.", "nothing from the edit is saved")
    }

    @Test func anAppEditAfterTheLearnerChangedTheAppKeepsBoth() async throws {
        store.save(Knows(apps: [.chrome: "Work profile for GitHub."]))
        var asked = 0
        let (_, to) = try await store.change { knows in
            asked += 1
            if asked == 1 { store.update { $0.apps[.chrome] = "Work profile for GitHub. Home profile for shopping." } }
            let note = (knows.apps[.chrome] ?? "") + " Delton profile for random things."
            return try await AppsChange.ask("Delton is for random things", knowing: knows) { _, _ in #"{"apps": {"chrome": "\#(note)"}}"# }
        }
        #expect(asked == 2)
        #expect(to.apps[.chrome] == "Work profile for GitHub. Home profile for shopping. Delton profile for random things.")
    }

    @Test func mergingIntoSomeoneWhoChangedIsAskedAgain() {
        let before = Knows(people: [Person(name: "Priya S", note: "Sister."), Person(name: "Priya Sharma", note: "Lives in Pune.")])
        var now = before
        now.people[1].note = "Lives in Bengaluru."
        let merge = KnowsChange(people: [.init(name: "Priya S", rename: "Priya Sharma")])
        #expect(merge.withoutStale(from: before, to: now).people == [], "the person merged into changed too")
        #expect(merge.withoutStale(from: before, to: before) == merge)
    }

    @Test func aMergeTooLongForOneNoteSavesNothing() async throws {
        let long = (1...30).map { "Fact \($0)." }.joined(separator: " ")
        store.save(Knows(people: [Person(name: "Priya S", note: long), Person(name: "Priya Sharma", note: long.replacing("Fact", with: "Detail"))]))
        let before = store.load()
        await #expect(throws: MemoryFull.self) {
            _ = try await store.change { knows in
                try await PeopleChange.ask("Priya S is Priya Sharma", knowing: knows) { _, _ in
                    #"{"people": [{"name": "Priya S", "rename": "Priya Sharma"}]}"#
                }
            }
        }
        #expect(store.load() == before, "both people are kept whole")
    }

    @Test func anOldLongNoteElsewhereDoesNotBlockAnEdit() async throws {
        let apps = folder.appending(path: "apps", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let old = (1...40).map { "- old profile \($0) for something" }.joined(separator: "\n")
        try Data(old.utf8).write(to: apps.appending(path: "chrome.md"))
        let oldPeople = #"[{"name": "Saurabh", "lines": [\#((1...30).map { "\"Fact \($0) about work\"" }.joined(separator: ", "))]},"#
            + #" {"name": "Priya", "note": "Sister."}]"#
        try Data(oldPeople.utf8).write(to: folder.appending(path: "people.json"))
        #expect((store.load().apps[.chrome] ?? "").count > AppNotes.longest)
        #expect((store.load().person("saurabh")?.note ?? "").count > PeopleBook.longestNote)
        let (_, to) = try await store.change { knows in try await addChess(knows) }
        #expect(to.person("priya")?.note == "Sister. Likes chess.")
    }

    @Test func aPersonEditTooLongSavesNothing() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister.")]))
        let long = "Sister. " + String(repeating: "Likes chess. ", count: 40)
        await #expect(throws: MemoryFull.self) {
            _ = try await store.change { knows in
                try await PeopleChange.ask("add a lot", knowing: knows) { _, _ in reply([("Priya", long)]) }
            }
        }
        #expect(store.load().person("priya")?.note == "Sister.")
    }

    @Test func aMergeThatFitsStillWorks() async throws {
        store.save(Knows(people: [Person(name: "Priya S", note: "Sister."), Person(name: "Priya Sharma", note: "Lives in Pune.")]))
        let (_, to) = try await store.change { knows in
            try await PeopleChange.ask("Priya S is Priya Sharma", knowing: knows) { _, _ in
                #"{"people": [{"name": "Priya S", "rename": "Priya Sharma"}]}"#
            }
        }
        #expect(to.people == [Person(name: "Priya Sharma", note: "Lives in Pune. Sister.")])
    }

    @Test func theLearnerKeepsAShortNoteRatherThanCutOne() {
        let knows = Knows(people: [Person(name: "Priya", note: "Sister.")])
        let long = "Sister. " + String(repeating: "Likes chess. ", count: 40)
        let change = KnowsChange(people: [.init(name: "Priya", note: long), .init(name: "Rohan", note: long)])
        let learned = change.applied(to: knows, by: .learner, at: .now)
        #expect(learned.person("priya")?.note == "Sister.")
        #expect(learned.person("rohan") == nil, "a new person whose note is too long isn't added cut off")
        let short = KnowsChange(people: [.init(name: "Rohan", note: "Cousin.")]).applied(to: knows, by: .learner, at: .now)
        #expect(short.person("rohan")?.note == "Cousin.")
    }

    @Test func theLearnerKeepsATooLongAppNoteAsItWas() {
        let knows = Knows(apps: [.chrome: "Work profile for GitHub."])
        let long = String(repeating: "Profile for something. ", count: 60)
        let learned = KnowsChange(apps: ["chrome": long]).applied(to: knows, by: .learner, at: .now)
        #expect(learned.apps[.chrome] == "Work profile for GitHub.")
    }
}

struct HiddenNumberTests {
    @Test func numbersAreHiddenAndPutBackInOrder() {
        let person = Person(name: "Saurabh", note: "Colleague. Work: +91 98450 12345. Home: 080-2345-6789.")
        #expect(person.hidingNumbers.note == "Colleague. Work: (number 1). Home: (number 2).")
        let back = Person.numbersPutBack(from: person.note, into: "Colleague at 3S. Work: (number 1). Home: (number 2).")
        #expect(back == "Colleague at 3S. Work: +91 98450 12345. Home: 080-2345-6789.")
    }

    @Test func reorderedSentencesKeepTheRightNumbers() {
        let old = "Colleague. Work: +91 98450 12345. Home: 080-2345-6789."
        let back = Person.numbersPutBack(from: old, into: "Colleague at 3S. Home: (number 2). Work: (number 1).")
        #expect(back == "Colleague at 3S. Home: 080-2345-6789. Work: +91 98450 12345.")
    }

    @Test func aDroppedNumberIsAddedAtTheEnd() {
        let back = Person.numbersPutBack(from: "Sister. Work: +91 98450 12345. Home: 080-2345-6789.", into: "Sister. Work: (number 1).")
        #expect(back == "Sister. Work: +91 98450 12345. Number: 080-2345-6789.")
    }

    @Test func aMadeUpPlaceholderLeavesNothingBehind() {
        #expect(Person.numbersPutBack(from: "", into: "Cousin. Number: (number 1).") == "Cousin.")
        #expect(Person.numbersPutBack(from: "Sister. +91 98450 12345", into: "Sister. Work: (number 1). Home: (number 7).")
            == "Sister. Work: +91 98450 12345.")
        #expect(Person.numbersPutBack(from: "Sister.", into: "Sister. Lives in Pune.") == "Sister. Lives in Pune.")
    }

    @Test func aNumberTheLearnerTypedItselfIsKept() {
        #expect(Person.numbersPutBack(from: "Sister.", into: "Sister. Number: +91 99999 88888.") == "Sister. Number: +91 99999 88888.")
    }

    @Test func yourOwnEditCanRemoveANumber() {
        let knows = Knows(people: [Person(name: "Priya", note: "Sister. Number: +91 98450 12345.")])
        let change = KnowsChange(people: [.init(name: "Priya", note: "Sister.")])
        #expect(change.applied(to: knows, by: .user(removing: true), at: .now).person("priya")?.note == "Sister.")
    }
}

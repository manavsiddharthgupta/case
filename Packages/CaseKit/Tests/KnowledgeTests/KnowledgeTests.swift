import Foundation
@testable import Knowledge
import Testing

struct PeopleTests {
    private let people = [
        Person(name: "Priya Sharma", about: "Sister"), Person(name: "Devansh", about: "Friend"), Person(name: "Mom", about: "Mom"),
        Person(name: "Rahul Verma", about: "Friend"), Person(name: "Rahul Jain", about: "Colleague"), Person(name: "Al", about: "Neighbour"),
    ]

    private func named(_ text: String) -> [String] { PeopleBook.named(in: text, among: people).map(\.name) }

    @Test func aFirstNameFindsThePerson() {
        #expect(named("when's Priya coming?") == ["Priya Sharma"])
        #expect(named("tell devansh I'm late") == ["Devansh"])
        #expect(named("call MOM") == ["Mom"])
    }

    @Test func aFullNameFindsThePerson() {
        #expect(named("what did Priya Sharma say") == ["Priya Sharma"])
        #expect(named("ask Rahul Jain about it") == ["Rahul Jain"])
    }

    @Test func aFirstNameTwoPeopleShareFindsNeither() {
        #expect(named("tell Rahul I'm coming").isEmpty)
    }

    @Test func partOfAWordIsNotAName() {
        #expect(named("priyanka and devanshi are here").isEmpty)
        #expect(named("momentum is good").isEmpty)
    }

    @Test func shortFirstNamesNeedTheWholeName() {
        #expect(named("al is here") == ["Al"])
        #expect(named("all good").isEmpty)
    }

    @Test func savedPeopleComeBackAndSecretsAreHidden() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = PeopleBook(url: url)
        book.save([Person(name: "  Priya  Sharma ", about: "Sister, password: hunter22", numbers: ["+91 98450 12345", " "], close: true)])
        let saved = book.people
        #expect(saved.count == 1)
        #expect(saved.first?.name == "Priya Sharma")
        #expect(saved.first?.about.contains("hunter22") == false)
        #expect(saved.first?.numbers == ["+91 98450 12345"])
        #expect(saved.first?.close == true)
    }

    @Test func aMissingOrBrokenFileIsNobody() throws {
        #expect(PeopleBook(url: nil).people.isEmpty)
        let url = FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        #expect(PeopleBook(url: url).people.isEmpty)
    }

    @Test func aBrokenFileIsKeptAsideBeforeItIsWrittenOver() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString).json")
        let aside = url.appendingPathExtension("unreadable")
        defer { [url, aside].forEach { try? FileManager.default.removeItem(at: $0) } }
        try Data(#"[{"name": "Priya", broken"#.utf8).write(to: url)
        PeopleBook(url: url).save([Person(name: "Devansh", about: "Friend")])
        #expect(try String(contentsOf: aside, encoding: .utf8) == #"[{"name": "Priya", broken"#)
        #expect(PeopleBook(url: url).people.map(\.name) == ["Devansh"])
    }

    @Test func oneBadPersonDoesNotLoseTheOthers() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"name": "Priya", "about": "Sister"}, {"about": "no name"}, {"name": "Devansh"}]"#.utf8).write(to: url)
        #expect(PeopleBook(url: url).people.map(\.name) == ["Priya", "Devansh"])
    }

    @Test func theSamePersonTwiceBecomesOne() {
        let merged = PeopleBook.merged([Person(name: "Ananya", about: "Friend", numbers: ["1"]),
                                        Person(name: "ananya ", about: "", numbers: ["2"], close: true)])
        #expect(merged.count == 1)
        #expect(merged.first?.about == "Friend")
        #expect(merged.first?.numbers == ["1", "2"])
        #expect(merged.first?.close == true)
    }

    @Test func theNewestNumbersAreKept() {
        let person = PeopleBook.cleaned(Person(name: "Priya", about: "Sister", numbers: ["1", "2", "3", "4", "5"]))
        #expect(person.numbers == ["2", "3", "4", "5"])
    }

    @Test func numbersStayOutOfTheShortLine() {
        let person = Person(name: "Priya", about: "Sister", numbers: ["+91 98450 12345"], texting: "Hinglish")
        #expect(person.summary == "Priya: Sister · texting: Hinglish")
        #expect(person.line == "Priya: Sister · texting: Hinglish · +91 98450 12345")
    }
}

struct KnowsChangeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let knows = Knows(you: ["Name: Manav", "Work: lead engineer"],
                              people: [Person(name: "Priya Sharma", about: "Sister, lives in Pune", close: true)],
                              apps: [.messages: ["Texts in Hinglish"]])

    private func change(_ json: String) throws -> KnowsChange { try #require(KnowsChange.parse(json)) }

    @Test func linesAreAddedChangedAndKeptInOrder() throws {
        let changed = try change(#"{"you": {"add": ["Hours: works past midnight"], "change": [{"from": "work: Lead engineer", "to": "Work: lead engineer at 3S"}]}}"#)
            .applied(to: knows, by: .learner, at: now)
        #expect(changed.you == ["Name: Manav", "Work: lead engineer at 3S", "Hours: works past midnight"])
    }

    @Test func aLineAlreadyThereIsNotAddedTwice() throws {
        let changed = try change(#"{"you": {"add": ["name: manav"]}, "apps": {"messages": {"add": ["texts in hinglish"]}}}"#)
            .applied(to: knows, by: .learner, at: now)
        #expect(changed == knows)
    }

    @Test func removingOnlyHappensWhenAllowed() throws {
        let asked = try change(#"{"you": {"remove": ["Work: lead engineer"]}, "people": [{"name": "Priya", "forget": true}]}"#)
        #expect(asked.applied(to: knows, by: .learner, at: now) == knows)
        let removed = asked.applied(to: knows, by: .user(removing: true), at: now)
        #expect(removed.you == ["Name: Manav"])
        #expect(removed.people.isEmpty)
    }

    @Test func aChangedPersonKeepsWhatItSaidBefore() throws {
        let changed = try change(#"{"people": [{"name": "Priya", "about": "Sister, lives in Bengaluru", "texting": "Hinglish, short"}]}"#)
            .applied(to: knows, by: .learner, at: now)
        let priya = try #require(changed.people.first)
        #expect(priya.name == "Priya Sharma")
        #expect(priya.about == "Sister, lives in Bengaluru")
        #expect(priya.texting == "Hinglish, short")
        #expect(priya.before == [Person.Was("Sister, lives in Pune", until: now)])
        #expect(priya.close)
    }

    @Test func aNewPersonNeedsALine() throws {
        let changed = try change(#"{"people": [{"name": "Saurabh"}, {"name": "Rahul", "about": "Friend from college", "number": "+91 88840 11111"}]}"#)
            .applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.name) == ["Priya Sharma", "Rahul"])
        #expect(changed.people.last?.numbers == ["+91 88840 11111"])
        #expect(changed.people.last?.close == false)
    }

    @Test func onlyYouChangeWhoIsInEveryChat() throws {
        let notClose = try change(#"{"people": [{"name": "Priya", "close": false}]}"#)
        #expect(notClose.applied(to: knows, by: .learner, at: now).people.first?.close == true)
        #expect(notClose.applied(to: knows, by: .user(removing: false), at: now).people.first?.close == false)
        var unstarred = knows
        unstarred.people[0].close = false
        let close = try change(#"{"people": [{"name": "Priya", "close": true}]}"#)
        #expect(close.applied(to: unstarred, by: .learner, at: now).people.first?.close == false)
        let brother = try change(#"{"people": [{"name": "Rahul", "about": "Brother", "close": true}]}"#)
        #expect(brother.applied(to: knows, by: .learner, at: now).people.last?.close == false)
        #expect(brother.applied(to: knows, by: .user(removing: false), at: now).people.last?.close == true)
    }

    @Test func aDifferentSurnameIsADifferentPerson() throws {
        let knows = Knows(people: [Person(name: "Rahul Gupta", about: "Cousin")])
        let changed = try change(#"{"people": [{"name": "Rahul Verma", "about": "Colleague"}]}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.name) == ["Rahul Gupta", "Rahul Verma"])
        #expect(changed.people.first?.about == "Cousin")
    }

    @Test func aFullerNameIsTheSamePerson() throws {
        let knows = Knows(people: [Person(name: "Priya", about: "Sister")])
        let changed = try change(#"{"people": [{"name": "Priya Sharma", "texting": "Hinglish"}]}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.name) == ["Priya Sharma"])
        #expect(changed.people.first?.texting == "Hinglish")
    }

    @Test func aForgottenPersonIsNotLearnedAgainUnlessYouSaySo() throws {
        var knows = knows
        knows.forget("priya sharma")
        #expect(knows.people.isEmpty)
        let again = try change(#"{"people": [{"name": "Priya Sharma", "about": "Sister"}]}"#)
        #expect(again.applied(to: knows, by: .learner, at: now).people.isEmpty)
        let told = again.applied(to: knows, by: .user(removing: false), at: now)
        #expect(told.people.map(\.name) == ["Priya Sharma"])
        #expect(told.forgotten.isEmpty)
    }

    @Test func theLearnerNeverForgetsAnyone() throws {
        let forget = try change(#"{"people": [{"name": "Priya", "forget": true}]}"#)
        #expect(forget.applied(to: knows, by: .learner, at: now) == knows)
        #expect(forget.applied(to: knows, by: .user(removing: false), at: now) == knows)
        #expect(forget.applied(to: knows, by: .user(removing: true), at: now).people.isEmpty)
    }

    @Test func theSameNumberIsNotAddedTwice() throws {
        var knows = knows
        knows.people[0].numbers = ["+91 98450 12345"]
        let changed = try change(#"{"people": [{"name": "Priya", "number": "9845012345"}]}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed.people.first?.numbers == ["+91 98450 12345"])
    }

    @Test func anUnknownAppIsIgnored() throws {
        let changed = try change(#"{"apps": {"telegram": {"add": ["Uses it for work"]}}}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed == knows)
    }

    @Test func wordsAroundTheJSONAreIgnored() {
        #expect(KnowsChange.parse("Sure:\n```json\n{\"you\": {\"add\": [\"x\"]}}\n```") != nil)
        #expect(KnowsChange.parse("nothing to change") == nil)
    }
}

struct KnowsStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "knows-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func whatIsSavedComesBack() {
        let store = KnowsStore(folder: folder)
        let knows = Knows(you: ["Name: Manav"], people: [Person(name: "Priya", about: "Sister", close: true)],
                          apps: [.chrome: ["Work profile for GitHub"], .messages: [], .contacts: [], .reminders: []])
        #expect(store.save(knows) == knows)
        #expect(store.load() == knows)
    }

    @Test func oldFilesMoveOverOnceAndTheHistoryIsGone() throws {
        let knows = folder.appending(path: "knows", directoryHint: .isDirectory)
        let old = folder.appending(path: "about-you.md"), new = knows.appending(path: "you.md")
        let history = knows.appending(path: "history.jsonl")
        try FileManager.default.createDirectory(at: knows, withIntermediateDirectories: true)
        try Data("- Name: Manav\n- Work: 3S".utf8).write(to: old)
        try Data("{}".utf8).write(to: history)
        KnowsStore.moveOldFiles(support: folder, to: knows)
        #expect(AboutYou(url: new).lines == ["Name: Manav", "Work: 3S"])
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(!FileManager.default.fileExists(atPath: history.path))
        try Data("- Something newer".utf8).write(to: old)
        KnowsStore.moveOldFiles(support: folder, to: knows)
        #expect(AboutYou(url: new).lines == ["Name: Manav", "Work: 3S"])
    }

    @Test func whatChangedIsTheNewLinesAndChangedPeople() {
        let before = Knows(you: ["a"], people: [Person(name: "Priya", about: "Sister"), Person(name: "Devansh", about: "Friend")])
        var after = before
        after.you.append("b")
        after.people[0].about = "Sister in Pune"
        after.apps[.chrome] = ["Work profile"]
        #expect(after.changed(since: before) == ["b", "priya", "Work profile"])
        #expect(before.changed(since: before).isEmpty)
    }

    @Test func someoneRenamedWhileTheUndoRunsIsStillForgotten() {
        var knows = Knows(people: [Person(name: "Priya Sharma", about: "Sister"), Person(name: "Priyanka", about: "Friend")])
        knows.forget("priya")
        #expect(knows.people.map(\.name) == ["Priyanka"])
        #expect(knows.forgotten == ["priya", "priya sharma"])
    }

    @Test func forgottenPeopleAreRemembered() {
        let store = KnowsStore(folder: folder)
        store.save(Knows(people: [Person(name: "Priya", about: "Sister")]))
        store.update { $0.forget("priya") }
        #expect(store.load().people.isEmpty)
        #expect(store.load().forgotten == ["priya"])
    }

    @Test func anUpdateStartsFromWhatIsSavedNow() {
        let store = KnowsStore(folder: folder)
        let before = store.save(Knows(you: ["Name: Manav"]))
        store.update { $0.people.append(Person(name: "Priya", about: "Sister")) }
        let saved = store.update { $0.you = LinesChange.rebased(["Name: Manav Gupta"], from: before.you, onto: $0.you) }
        #expect(saved.you == ["Name: Manav Gupta"])
        #expect(saved.people.map(\.name) == ["Priya"])
    }

    @Test func aFailedUpdateSavesNothing() {
        let store = KnowsStore(folder: folder)
        store.save(Knows(you: ["Name: Manav"]))
        #expect(throws: MemoryFull.self) {
            try store.update { knows in
                knows.you.append(String(repeating: "x", count: AboutYou.longest))
                guard AboutYou().fits(knows.you) else { throw MemoryFull() }
            }
        }
        #expect(store.load().you == ["Name: Manav"])
    }

    @Test func tooMuchIsCutAtALine() {
        let notes = AppNotes(.messages, folder: folder)
        notes.save(lines: (0..<100).map { "Line number \($0) about texting" })
        #expect(notes.lines.count < 100)
        #expect(notes.lines.allSatisfy { $0.hasPrefix("Line number") && $0.hasSuffix("about texting") })
    }
}

struct PeopleChangeTests {
    private let knows = Knows(people: [Person(name: "Saurabh", about: "Friend"), Person(name: "Priya", about: "Sister", close: true)])

    @Test func aCorrectionChangesThePerson() async throws {
        var sent = ""
        let changed = try await PeopleChange.apply("Saurabh is a colleague, not a friend", to: knows) { text, _ in
            sent = text
            return #"{"people": [{"name": "Saurabh", "about": "Colleague at 3S"}]}"#
        }
        #expect(sent.contains("- Priya: Sister [close]"))
        #expect(sent.contains("- Saurabh: Friend"))
        #expect(changed.people.first?.about == "Colleague at 3S")
    }

    @Test func onlyPeopleWhoMatterAndNoNumbersAreSent() async throws {
        let knows = Knows(people: [Person(name: "Priya", about: "Sister", numbers: ["+91 98450 12345"], close: true),
                                   Person(name: "Dr. Mehta", about: "Dentist"), Person(name: "Saurabh", about: "Colleague")])
        var sent = ""
        _ = try await PeopleChange.apply("Saurabh moved to Pune", to: knows) { text, _ in
            sent = text
            return "{}"
        }
        #expect(sent.contains("Priya: Sister [close]"))
        #expect(sent.contains("Saurabh: Colleague"))
        #expect(!sent.contains("Mehta"))
        #expect(!sent.contains("98450"))
    }

    @Test func unstarringByTypingWorks() async throws {
        let changed = try await PeopleChange.apply("Priya isn't that close anymore", to: knows) { _, _ in
            #"{"people": [{"name": "Priya", "close": false}]}"#
        }
        #expect(changed.person("priya")?.close == false)
    }

    @Test func forgettingNeedsTheUserToAskForIt() async throws {
        let reply = #"{"people": [{"name": "Saurabh", "forget": true}]}"#
        let kept = try await PeopleChange.apply("Saurabh moved", to: knows) { _, _ in reply }
        #expect(kept.people.count == 2)
        let forgot = try await PeopleChange.apply("forget Saurabh", to: knows) { _, _ in reply }
        #expect(forgot.people.map(\.name) == ["Priya"])
    }

    @Test func onlyPeopleChangeFromThisBox() async throws {
        let changed = try await PeopleChange.apply("I'm Manav", to: knows) { _, _ in #"{"you": {"add": ["Name: Manav"]}, "people": []}"# }
        #expect(changed == knows)
    }

    @Test func aReplyWithoutJSONFails() async {
        await #expect(throws: PeopleChange.Failure.notUnderstood) {
            _ = try await PeopleChange.apply("who?", to: knows) { _, _ in "I'm not sure" }
        }
        await #expect(throws: PeopleChange.Failure.nothingAsked) {
            _ = try await PeopleChange.apply("  ", to: knows) { _, _ in "" }
        }
    }
}

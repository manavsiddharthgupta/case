import Foundation
@testable import Knowledge
import Testing

struct PeopleTests {
    private let people = [
        Person(name: "Priya Sharma", note: "Sister"), Person(name: "Devansh", note: "Friend"), Person(name: "Mom", note: "Mom"),
        Person(name: "Rahul Verma", note: "Friend"), Person(name: "Rahul Jain", note: "Colleague"), Person(name: "Al", note: "Neighbour"),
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
        book.save([Person(name: "  Priya  Sharma ", note: "Sister, password: hunter22.   Number: +91 98450 12345.")])
        let saved = book.people
        #expect(saved.count == 1)
        #expect(saved.first?.name == "Priya Sharma")
        #expect(saved.first?.note.contains("hunter22") == false)
        #expect(saved.first?.note.contains("  ") == false)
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
        PeopleBook(url: url).save([Person(name: "Devansh", note: "Friend")])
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
        let merged = PeopleBook.merged([Person(name: "Ananya", note: "Friend."), Person(name: "ananya ", note: "Lives in Pune.")])
        #expect(merged.count == 1)
        #expect(merged.first?.note == "Friend. Lives in Pune.")
    }

    @Test func aLongNoteIsCutAtASentence() {
        let person = PeopleBook.cleaned(Person(name: "Priya", note: (1...60).map { "Fact number \($0)." }.joined(separator: " ")))
        #expect(person.note.count <= PeopleBook.longestNote)
        #expect(person.note.hasSuffix("."))
    }

    @Test func theListKeepsNumbers() {
        let person = Person(name: "Priya", note: "Sister. You text her on WhatsApp. Number: +91 98450 12345.")
        #expect(Knows.list([person]) == "- Priya: Sister. You text her on WhatsApp. Number: +91 98450 12345.")
    }

    @Test(arguments: [
        (#"[{"name": "Priya", "about": "Sister", "texting": "WhatsApp, Hinglish", "numbers": ["+91 98450 12345"], "close": true}]"#,
         "Sister. You text them on WhatsApp, Hinglish. Number: +91 98450 12345."),
        (#"[{"name": "Priya", "about": "Sister", "texting": "Hinglish, short"}]"#, "Sister. You text them in Hinglish, short."),
        (#"[{"name": "Priya", "lines": ["Sister", "Lives in Pune."]}]"#, "Sister. Lives in Pune."),
        (#"[{"name": "Priya", "note": "Sister."}]"#, "Sister."),
    ])
    func olderFilesBecomeANote(_ file: String, _ note: String) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(file.utf8).write(to: url)
        let book = PeopleBook(url: url)
        #expect(book.people.first?.note == note)
        book.save(book.people)
        let written = try String(contentsOf: url, encoding: .utf8)
        #expect(written.contains("note") && !written.contains("about") && !written.contains("close") && !written.contains("lines"))
    }
}

struct KnowsChangeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let knows = Knows(you: ["Name: Manav", "Work: lead engineer"],
                              people: [Person(name: "Priya Sharma", note: "Sister. Lives in Pune.")],
                              apps: [.messages: "Texts in Hinglish."])

    private func change(_ json: String) throws -> KnowsChange { try #require(KnowsChange.parse(json)) }

    @Test func linesAreAddedChangedAndKeptInOrder() throws {
        let changed = try change(#"{"you": {"add": ["Hours: works past midnight"], "change": [{"from": "work: Lead engineer", "to": "Work: lead engineer at 3S"}]}}"#)
            .applied(to: knows, by: .learner, at: now)
        #expect(changed.you == ["Name: Manav", "Work: lead engineer at 3S", "Hours: works past midnight"])
    }

    @Test func aLineAlreadyThereIsNotAddedTwice() throws {
        let changed = try change(#"{"you": {"add": ["name: manav"]}}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed == knows)
    }

    @Test func removingOnlyHappensWhenAllowed() throws {
        let asked = try change(#"{"you": {"remove": ["Work: lead engineer"]}, "people": [{"name": "Priya", "forget": true}]}"#)
        #expect(asked.applied(to: knows, by: .learner, at: now) == knows)
        let removed = asked.applied(to: knows, by: .user(removing: true), at: now)
        #expect(removed.you == ["Name: Manav"])
        #expect(removed.people.isEmpty)
    }

    @Test func aPersonsNoteIsRewritten() throws {
        let changed = try change(#"{"people": [{"name": "Priya", "note": "Sister. Lives in Bengaluru. You text her on WhatsApp."}]}"#)
            .applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.note) == ["Sister. Lives in Bengaluru. You text her on WhatsApp."])
    }

    @Test func aNewPersonNeedsANote() throws {
        let changed = try change(#"{"people": [{"name": "Saurabh"}, {"name": "Rahul", "note": "Friend from college."}]}"#)
            .applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.name) == ["Priya Sharma", "Rahul"])
        #expect(changed.people.last?.note == "Friend from college.")
    }

    @Test func aNoteThatLosesTooMuchIsKeptOnlyWhenYouAskToRemove() throws {
        let knows = Knows(people: [Person(name: "Priya", note: "Sister. Lives in Bengaluru. You text her on WhatsApp in Hinglish.")])
        let shorter = try change(#"{"people": [{"name": "Priya", "note": "Sister."}]}"#)
        #expect(shorter.applied(to: knows, by: .learner, at: now) == knows)
        #expect(shorter.applied(to: knows, by: .user(removing: false), at: now) == knows)
        #expect(shorter.applied(to: knows, by: .user(removing: true), at: now).people.first?.note == "Sister.")
    }

    @Test func appsGetANoteToo() throws {
        let changed = try change(#"{"apps": {"chrome": "Profiles: A for work, B for home.", "messages": ""}}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed.apps[.chrome] == "Profiles: A for work, B for home.")
        #expect(changed.apps[.messages] == "Texts in Hinglish.", "an empty reply never clears a note")
    }

    @Test func aDifferentSurnameIsADifferentPerson() throws {
        let knows = Knows(people: [Person(name: "Rahul Gupta", note: "Cousin")])
        let changed = try change(#"{"people": [{"name": "Rahul Verma", "note": "Colleague."}]}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.name) == ["Rahul Gupta", "Rahul Verma"])
        #expect(changed.people.first?.note == "Cousin")
    }

    @Test func aFullerNameIsTheSamePerson() throws {
        let knows = Knows(people: [Person(name: "Priya", note: "Sister")])
        let changed = try change(#"{"people": [{"name": "Priya Sharma", "note": "Sister. Texts in Hinglish."}]}"#).applied(to: knows, by: .learner, at: now)
        #expect(changed.people.map(\.name) == ["Priya Sharma"])
        #expect(changed.people.first?.note == "Sister. Texts in Hinglish.")
    }

    @Test func aForgottenPersonIsNotLearnedAgainUnlessYouSaySo() throws {
        var knows = knows
        knows.forget("priya sharma")
        #expect(knows.people.isEmpty)
        let again = try change(#"{"people": [{"name": "Priya Sharma", "note": "Sister."}]}"#)
        #expect(again.applied(to: knows, by: .learner, at: now).people.isEmpty)
        let told = again.applied(to: knows, by: .user(removing: false), at: now)
        #expect(told.people.map(\.name) == ["Priya Sharma"])
        #expect(told.forgotten.isEmpty)
    }

    @Test func onlyYouCanRenameSomeone() throws {
        let knows = Knows(people: [Person(name: "Nayanshi", note: "Sister"), Person(name: "Devansh", note: "Friend")])
        let rename = try change(#"{"people": [{"name": "Nayanshi", "rename": "Nayansi"}]}"#)
        #expect(rename.applied(to: knows, by: .user(removing: false), at: now).people.map(\.name) == ["Nayansi", "Devansh"])
        #expect(rename.applied(to: knows, by: .learner, at: now).people.map(\.name) == ["Nayanshi", "Devansh"])
        let blank = try change(#"{"people": [{"name": "Nayanshi", "rename": "  "}]}"#)
        #expect(blank.applied(to: knows, by: .user(removing: false), at: now) == knows)
    }

    @Test func sayingTwoPeopleAreOneMergesThem() throws {
        let knows = Knows(people: [Person(name: "Deepansh", note: "Colleague on PMS auth."), Person(name: "Debash", note: "Works on Case.")])
        let merge = try change(#"{"people": [{"name": "Debash", "rename": "Deepansh"}]}"#)
        let merged = merge.applied(to: knows, by: .user(removing: false), at: now)
        #expect(merged.people.map(\.name) == ["Deepansh"])
        #expect(merged.people.first?.note == "Colleague on PMS auth. Works on Case.")
        #expect(merge.applied(to: knows, by: .learner, at: now) == knows, "only you can merge")
    }

    @Test func theLearnerNeverForgetsAnyone() throws {
        let forget = try change(#"{"people": [{"name": "Priya", "forget": true}]}"#)
        #expect(forget.applied(to: knows, by: .learner, at: now) == knows)
        #expect(forget.applied(to: knows, by: .user(removing: false), at: now) == knows)
        #expect(forget.applied(to: knows, by: .user(removing: true), at: now).people.isEmpty)
    }

    @Test func anUnknownAppIsIgnored() throws {
        let changed = try change(#"{"apps": {"telegram": "Uses it for work."}}"#).applied(to: knows, by: .learner, at: now)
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
        let knows = Knows(you: ["Name: Manav"], people: [Person(name: "Priya", note: "Sister")],
                          apps: [.chrome: "Work profile for GitHub.", .messages: "", .contacts: "", .reminders: "", .whatsapp: "Short replies, Hinglish with friends."])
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

    @Test func someoneRenamedWhileTheUndoRunsIsStillForgotten() {
        var knows = Knows(people: [Person(name: "Priya Sharma", note: "Sister"), Person(name: "Priyanka", note: "Friend")])
        knows.forget("priya")
        #expect(knows.people.map(\.name) == ["Priyanka"])
        #expect(knows.forgotten == ["priya", "priya sharma"])
    }

    @Test func forgottenPeopleAreRemembered() {
        let store = KnowsStore(folder: folder)
        store.save(Knows(people: [Person(name: "Priya", note: "Sister")]))
        store.update { $0.forget("priya") }
        #expect(store.load().people.isEmpty)
        #expect(store.load().forgotten == ["priya"])
    }

    @Test func anUpdateStartsFromWhatIsSavedNow() {
        let store = KnowsStore(folder: folder)
        let before = store.save(Knows(you: ["Name: Manav"]))
        store.update { $0.people.append(Person(name: "Priya", note: "Sister")) }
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

    @Test func aLongAppNoteIsCutAtASentence() {
        let notes = AppNotes(.messages, folder: folder)
        notes.save(note: (0..<100).map { "Sentence number \($0) about texting." }.joined(separator: " "))
        #expect(notes.note.count <= AppNotes.longest)
        #expect(notes.note.hasSuffix("about texting."))
    }

    @Test func anOldAppFileReadsAsANote() throws {
        let apps = folder.appending(path: "apps", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try Data("- main (manav): general use\n- keogramlabs: work".utf8).write(to: apps.appending(path: "chrome.md"))
        #expect(AppNotes(.chrome, folder: apps).note == "main (manav): general use. keogramlabs: work.")
    }
}

struct PeopleChangeTests {
    private let knows = Knows(people: [Person(name: "Saurabh", note: "Friend"), Person(name: "Priya", note: "Sister")])

    @Test func aCorrectionChangesThePerson() async throws {
        var sent = ""
        let changed = try await PeopleChange.apply("Saurabh is a colleague, not a friend", to: knows) { text, _ in
            sent = text
            return #"{"people": [{"name": "Saurabh", "note": "Colleague at 3S."}]}"#
        }
        #expect(sent.contains("- Priya: Sister"))
        #expect(sent.contains("- Saurabh: Friend"))
        #expect(changed.people.first?.note == "Colleague at 3S.")
    }

    @Test func everyoneIsSentForYourOwnEdits() async throws {
        let knows = Knows(people: [Person(name: "Priya", note: "Sister. +91 98450 12345"),
                                   Person(name: "Dr. Mehta", note: "Dentist"), Person(name: "Saurabh", note: "Colleague")])
        var sent = ""
        _ = try await PeopleChange.apply("Saurabh moved to Pune", to: knows) { text, _ in
            sent = text
            return "{}"
        }
        #expect(sent.contains("Priya: Sister. +91 98450 12345"), "your own edits see the number so they can change it")
        #expect(sent.contains("Saurabh: Colleague"))
        #expect(sent.contains("Dr. Mehta: Dentist"), "everyone goes, so a misspelled name can still be matched")
    }

    @Test func namedPeopleComeFirst() {
        let knows = Knows(people: [Person(name: "Zed", note: "x"), Person(name: "Priya", note: "Sister"),
                                   Person(name: "Saurabh", note: "Colleague")])
        #expect(knows.peopleToSend(namedFirstIn: "ask Saurabh").map(\.name) == ["Saurabh", "Zed", "Priya"])
    }

    @Test func whatCaseKnowsAboutYouGoesAlongForContext() async throws {
        let knows = Knows(you: ["Projects: CartBook, PMS assistant, MFA"], people: [Person(name: "Deepansh", note: "Colleague")])
        var sent = ""
        _ = try await PeopleChange.apply("Deepansh works on all my projects except MFA", to: knows) { text, _ in
            sent = text
            return "{}"
        }
        #expect(sent.contains("- Projects: CartBook, PMS assistant, MFA"))
        #expect(sent.contains("Deepansh: Colleague"))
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

    @Test func whenUnsureCaseAsksAndChangesNothing() async {
        await #expect(throws: KnowsChange.Failure.unsure("Did you mean Deepansh or Devansh?")) {
            _ = try await PeopleChange.apply("Debash works on Case", to: knows) { _, _ in #"{"ask": "Did you mean Deepansh or Devansh?"}"# }
        }
    }

    @Test func theAppsBoxSeesEveryAppAndChangesOnlyTheOneAsked() async throws {
        let knows = Knows(you: ["Projects: CartBook"], apps: [.chrome: "Work profile for GitHub.", .messages: "You text Mom in Hindi."])
        var sent = ""
        let asked = try await AppsChange.ask("in chrome my home profile is for shopping", knowing: knows) { text, _ in
            sent = text
            return #"{"apps": {"chrome": "Work profile for GitHub. Home profile for shopping."}}"#
        }
        let changed = asked.applied(to: knows)
        #expect(sent.contains("- chrome (Chrome): Work profile for GitHub."))
        #expect(sent.contains("- contacts (Contacts): (empty)"))
        #expect(sent.contains("Projects: CartBook"))
        #expect(changed.apps[.chrome] == "Work profile for GitHub. Home profile for shopping.")
        #expect(changed.apps[.messages] == "You text Mom in Hindi.")
    }

    @Test func clearingAnAppNeedsYouToAsk() async throws {
        let knows = Knows(apps: [.chrome: "Work profile for GitHub."])
        let reply: (String, String) async throws -> String = { _, _ in #"{"apps": {"chrome": ""}}"# }
        #expect(try await AppsChange.ask("chrome is fine", knowing: knows, ask: reply).applied(to: knows).apps[.chrome] == "Work profile for GitHub.")
        #expect(try await AppsChange.ask("clear chrome", knowing: knows, ask: reply).applied(to: knows).apps[.chrome] == "")
    }

    @Test func theAppsBoxAsksWhenItCantTell() async {
        await #expect(throws: KnowsChange.Failure.unsure("Which app do you mean?")) {
            _ = try await AppsChange.ask("use the work one", knowing: Knows()) { _, _ in #"{"ask": "Which app do you mean?"}"# }
        }
    }

    @Test func aReplyWithoutJSONFails() async {
        await #expect(throws: KnowsChange.Failure.notUnderstood) {
            _ = try await PeopleChange.apply("who?", to: knows) { _, _ in "I'm not sure" }
        }
        await #expect(throws: KnowsChange.Failure.nothingAsked) {
            _ = try await PeopleChange.apply("  ", to: knows) { _, _ in "" }
        }
    }
}

struct ProjectsLineTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "projects-line-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func theOldProjectsLineLeavesAboutYou() throws {
        let knows = folder.appending(path: "knows", directoryHint: .isDirectory)
        let you = knows.appending(path: "you.md")
        try FileManager.default.createDirectory(at: knows, withIntermediateDirectories: true)
        try Data("- Name: Manav\n- Projects: askluma, CartBook\n- projects: lower case too\n- Likes short emails\n- Works on projects at night".utf8).write(to: you)
        KnowsStore.moveOldFiles(support: folder, to: knows)
        #expect(AboutYou(url: you).lines == ["Name: Manav", "Likes short emails", "Works on projects at night"])
        let before = try FileManager.default.attributesOfItem(atPath: you.path)[.modificationDate] as? Date
        KnowsStore.moveOldFiles(support: folder, to: knows)
        #expect(try FileManager.default.attributesOfItem(atPath: you.path)[.modificationDate] as? Date == before, "nothing is written when there's no line")
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func noAboutYouFileIsFine() {
        KnowsStore.moveOldFiles(support: folder, to: folder.appending(path: "nothing"))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "nothing/you.md").path))
    }
}

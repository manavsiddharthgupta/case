import Foundation
@testable import Notes
import Testing

private final class Setup: @unchecked Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID().uuidString)")
    var calendar = Calendar(identifier: .gregorian)
    var now: Date
    lazy var store = try! NotesStore(folder: folder, index: nil, calendar: calendar) { [unowned self] in now }

    init(_ day: String = "2026-11-27", hour: Int = 14) {
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        now = Day(day)!.at(hour: hour, minute: 5, in: calendar)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func file(_ name: String) -> String? {
        try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    func move(to day: String, hour: Int) {
        now = Day(day)!.at(hour: hour, in: calendar)
    }
}

struct NoteLineTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    @Test func readsBackWhatItWrites() {
        let entry = Entry(
            id: "a1b2c3d4", at: Day("2026-11-27")!.at(hour: 14, minute: 5, in: calendar), text: "Keycloak vs Auth0 compared",
            source: .website, link: URL(string: "https://auth0.com/compare"), project: "MFA", reminder: "R-1"
        )
        let line = NoteLine.text(of: entry, in: calendar)
        #expect(line.hasPrefix("- 14:05 · Keycloak"))
        #expect(NoteLine.entries(in: line, day: Day("2026-11-27")!, name: "x.md", calendar: calendar) == [entry])
    }

    @Test func aLearnedNoteSaysSoAndOthersDont() {
        let at = Day("2026-11-27")!.at(hour: 1, minute: 14, in: calendar)
        let learned = Entry(id: "l1", at: at, text: "Got a PMS update from Shiva", project: "PMS", isLearned: true)
        let told = Entry(id: "t1", at: at, text: "Call Rahul")
        let learnedLine = NoteLine.text(of: learned, in: calendar), toldLine = NoteLine.text(of: told, in: calendar)
        #expect(learnedLine.contains(#""learned":true"#))
        #expect(!toldLine.contains("learned"), "notes you saved keep the line they always had")
        #expect(NoteLine.entries(in: learnedLine + "\n" + toldLine, day: Day("2026-11-27")!, name: "x.md", calendar: calendar)
            .map(\.isLearned) == [true, false])
        #expect(NoteLine.entries(in: #"- 09:00 · Old note <!-- case {"id":"o1","source":"chat"} -->"#, day: Day("2026-11-27")!,
                                 name: "x.md", calendar: calendar).first?.isLearned == false)
        #expect(NoteLine.entries(in: "- 09:00 · Typed by hand", day: Day("2026-11-27")!, name: "x.md", calendar: calendar)
            .first?.isLearned == false)
    }

    @Test func oldLinesGetARealSource() {
        let file = """
            - 09:00 · Saw this <!-- case {"id":"a","source":"Google Chrome — River"} -->
            - 09:01 · Paid rent <!-- case {"amount":"32000","id":"b","kind":"payment","source":"Ghostty"} -->
            - 09:02 · Airtel bill <!-- case {"id":"c","kind":"bill","path":"~/Downloads/airtel.pdf","source":"Downloads — airtel.pdf"} -->
            - 09:03 · A page <!-- case {"id":"d","link":"https://river.com","source":"Google Chrome"} -->
            - 09:04 · Learned <!-- case {"id":"e","source":"after chat"} -->
            """
        let entries = NoteLine.entries(in: file, day: Day("2026-11-27")!, name: "x.md", calendar: calendar)
        #expect(entries.map(\.source) == [.chat, .chat, .file("airtel.pdf"), .website, .chat])
        #expect(entries[1].text == "Paid rent")
    }

    @Test func handTypedLinesAreNotesToo() {
        let file = "# Friday\n\n- called the bank\nPick up keys\n- 09:30 · Standup moved to 10"
        let entries = NoteLine.entries(in: file, day: Day("2026-11-27")!, name: "2026-11-27.md", calendar: calendar)
        #expect(entries.map(\.text) == ["called the bank", "Pick up keys", "Standup moved to 10"])
        #expect(entries.map(\.id) == ["2026-11-27.md-3", "2026-11-27.md-4", "2026-11-27.md-5"])
    }

    @Test func sourcesReadBackAsWritten() {
        let link = URL(string: "https://river.com")
        let sources: [(NoteSource, URL?)] = [(.chat, link), (.chat, nil), (.website, link), (.file(""), nil), (.file("airtel.pdf"), nil)]
        for (number, (source, link)) in sources.enumerated() {
            let entry = Entry(id: "n\(number)", at: Day("2026-11-27")!.at(hour: 9, in: calendar), text: "Note", source: source, link: link)
            let line = NoteLine.text(of: entry, in: calendar)
            #expect(NoteLine.entries(in: line, day: Day("2026-11-27")!, name: "x.md", calendar: calendar) == [entry], "\(source)")
        }
    }

    @Test func aRepeatedIDGetsItsLineNumber() {
        let file = """
            - 09:00 · Paid rent <!-- case {"id":"a"} -->
            - 09:00 · Paid rent <!-- case {"id":"a"} -->
            - 09:05 · Edited by Case <!-- case {"id":"x.md-1"} -->
            """
        let entries = NoteLine.entries(in: file, day: Day("2026-11-27")!, name: "x.md", calendar: calendar)
        #expect(entries.map(\.id) == ["a", "x.md-2", "x.md-3"])
    }

    @Test func windowsLineEndingsSplitTheSameWay() {
        let file = "# Friday\r\n\r\n- 09:00 · Paid rent <!-- case {\"id\":\"a\"} -->\r\n- typed by hand\r\n"
        let entries = NoteLine.entries(in: file, day: Day("2026-11-27")!, name: "x.md", calendar: calendar)
        #expect(entries.map(\.text) == ["Paid rent", "typed by hand"])
        #expect(entries.map(\.id) == ["a", "x.md-4"])
    }
}

struct NotesStoreTests {
    @Test func savesToTodaysFile() async throws {
        let setup = Setup()
        try await setup.store.add("Priya lands Sunday 6:30 pm, terminal 2")
        let file = try #require(setup.file("2026-11-27.md"))
        #expect(file.hasPrefix("# Friday, 27 November 2026\n\n- 14:05 · Priya lands Sunday 6:30 pm, terminal 2 <!-- case "))
    }

    @Test func passwordsAreHiddenBeforeSaving() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("Office wifi password: hunter22\nfloor 3")
        #expect(entry.text == "Office wifi password: [hidden by Case] floor 3")
        #expect(setup.file("2026-11-27.md")?.contains("hunter22") == false)
    }

    @Test func searchesWithAnyPunctuation() async throws {
        let setup = Setup()
        try await setup.store.add("Flight BLR-DEL on 12 Dec, PNR 4XK9QZ")
        try await setup.store.add("Lunch with Priya")
        for query in ["BLR-DEL", "\"pnr\"", "4xk9", "flight AND OR", "priya's"] {
            #expect(try await setup.store.search(query).count == 1, "\(query)")
        }
        #expect(try await setup.store.search("—").isEmpty)
    }

    @Test func searchFallsBackToAnyWord() async throws {
        let setup = Setup()
        try await setup.store.add("Priya lands Sunday")
        #expect(try await setup.store.search("when does priya land").map(\.text) == ["Priya lands Sunday"])
    }

    @Test func searchStaysInTheDates() async throws {
        let setup = Setup()
        try await setup.store.add("Paid rent")
        setup.move(to: "2026-11-30", hour: 10)
        try await setup.store.add("Paid electricity")
        #expect(try await setup.store.search("paid", from: Day("2026-11-28")).map(\.text) == ["Paid electricity"])
    }

    @Test func removesTheLine() async throws {
        let setup = Setup()
        let kept = try await setup.store.add("Keep this")
        let gone = try await setup.store.add("Remove this")
        #expect(try await setup.store.remove(gone.id)?.text == "Remove this")
        #expect(setup.file("2026-11-27.md")?.contains("Remove this") == false)
        #expect(try await setup.store.search("this").map(\.id) == [kept.id])
        #expect(try await setup.store.remove("nope") == nil)
    }

    @Test func picksUpEditsMadeByHand() async throws {
        let setup = Setup()
        try await setup.store.add("First")
        let url = setup.folder.appending(path: "2026-11-27.md")
        try (try String(contentsOf: url, encoding: .utf8) + "- typed by hand about mangoes\n").write(to: url, atomically: true, encoding: .utf8)
        let found = try await setup.store.search("mangoes")
        #expect(found.map(\.text) == ["typed by hand about mangoes"])
        #expect(try await setup.store.remove(found[0].id) != nil)
        #expect(setup.file("2026-11-27.md")?.contains("mangoes") == false)
    }

    @Test func relatedNotesNeedEveryWordThatMatters() async throws {
        let setup = Setup()
        try await setup.store.add("Priya flies to Delhi on 20 Dec, IndiGo 6E-203")
        try await setup.store.add("Paid the Airtel bill")
        #expect(try await setup.store.related("when is Priya's IndiGo to Delhi?", limit: 4).map(\.text) == ["Priya flies to Delhi on 20 Dec, IndiGo 6E-203"])
        #expect(try await setup.store.related("what's the weather in Goa?", limit: 4).isEmpty)
        #expect(try await setup.store.related("kya hai", limit: 4).isEmpty)
    }

    @Test func daysComeWithFreshSummariesOnly() async throws {
        let setup = Setup()
        try await setup.store.add("Worked on Case")
        setup.move(to: "2026-11-28", hour: 9)
        await setup.store.endOfDay { _ in "Worked on Case." }
        #expect(try await setup.store.days(from: Day("2026-11-27")!, to: Day("2026-11-28")!).map(\.summary) == ["Worked on Case."])

        let url = setup.folder.appending(path: "2026-11-27.md")
        try (try String(contentsOf: url, encoding: .utf8) + "- late idea\n").write(to: url, atomically: true, encoding: .utf8)
        #expect(try await setup.store.days(from: Day("2026-11-27")!, to: Day("2026-11-27")!).first?.summary == nil)
    }
}

struct EndOfDayTests {
    @Test func sumsUpFinishedDaysOnce() async throws {
        let setup = Setup()
        try await setup.store.add("Worked on Case")
        let asked = Counter()

        await setup.store.endOfDay { _ in asked.add(); return "summary" }
        #expect(asked.count == 0)

        setup.move(to: "2026-11-27", hour: 23)
        await setup.store.endOfDay { note in
            asked.add()
            #expect(note.contains("Worked on Case"))
            return "Worked on Case."
        }
        await setup.store.endOfDay { _ in asked.add(); return "again" }
        #expect(asked.count == 1)
        #expect(setup.file("2026-11-27.summary.md") == "Worked on Case.")
    }

    @Test func aFailedSummaryIsTriedAgain() async throws {
        let setup = Setup()
        try await setup.store.add("Worked on Case")
        setup.move(to: "2026-11-29", hour: 8)
        await setup.store.endOfDay { _ in throw CancellationError() }
        #expect(setup.file("2026-11-27.summary.md") == nil)
        await setup.store.endOfDay { _ in "Worked on Case." }
        #expect(setup.file("2026-11-27.summary.md") == "Worked on Case.")
    }

    @Test func emptyDaysAreSkipped() async throws {
        let setup = Setup()
        try "# Friday\n\n".write(to: setup.folder.appending(path: "2026-11-27.md"), atomically: true, encoding: .utf8)
        setup.move(to: "2026-11-28", hour: 8)
        let asked = Counter()
        await setup.store.endOfDay { _ in asked.add(); return "x" }
        #expect(asked.count == 0)
    }

    @Test func everyNoteStaysAfter11pm() async throws {
        let setup = Setup()
        try await setup.store.add("Parked at B2")
        setup.move(to: "2026-11-28", hour: 8)
        await setup.store.endOfDay { _ in "Parked at B2." }
        #expect(try await setup.store.search("parked").count == 1)
        #expect(setup.file("2026-11-27.md")?.contains("Parked at B2") == true)
    }

    @Test func nextRunIsTheComing11pm() async throws {
        let setup = Setup()
        let calendar = setup.calendar
        #expect(setup.store.nextEndOfDay(after: setup.now) == Day("2026-11-27")!.at(hour: 23, in: calendar))
        #expect(setup.store.nextEndOfDay(after: Day("2026-11-27")!.at(hour: 23, in: calendar)) == Day("2026-11-28")!.at(hour: 23, in: calendar))
    }
}

private final class Counter: @unchecked Sendable {
    private(set) var count = 0
    func add() { count += 1 }
}

struct LinkNoteTests {
    @Test func aNoteKeepsItsLinkAfterARebuild() async throws {
        let setup = Setup()
        let link = URL(string: "https://razorpay.com/blog/upi?id=5")!
        let entry = try await setup.store.add("Article on how UPI works", link: link)
        #expect(setup.file("2026-11-27.md")?.contains(#""link":"https://razorpay.com/blog/upi?id=5""#) == true)
        let rebuilt = try NotesStore(folder: setup.folder, index: nil, calendar: setup.calendar) { setup.now }
        #expect(try await rebuilt.note(entry.id)?.link == link)
    }

    @Test func aLinkIsCleanedBeforeItIsWritten() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("Order page", link: URL(string: "https://me:pw@shop.com/order?token=abc&utm_source=mail&id=7"))
        #expect(entry.link?.absoluteString == "https://shop.com/order?id=7")
        let file = try #require(setup.file("2026-11-27.md"))
        #expect(!file.contains("token") && !file.contains("pw@") && !file.contains("utm_"))
    }

    @Test func aPageThatIsNotOnTheWebKeepsNoLink() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("New tab", link: URL(string: "chrome://newtab/"))
        #expect(entry.link == nil)
        #expect(setup.file("2026-11-27.md")?.contains(#""link""#) == false)
    }
}

struct ChangingNotesTests {
    @Test func aNoteCanBeChangedInPlace() async throws {
        let setup = Setup()
        try await setup.store.createProject("CartBook")
        let entry = try await setup.store.add("Update Wed 9 Dec 2026, CartBook: the $5 plan is done")
        try await setup.store.add("Something else")
        let changed = try await setup.store.update(entry.id) { entry in
            entry.text = "The $5 plan is done"
            entry.project = " CartBook "
            entry.reminder = "R-9"
        }
        #expect(changed?.project == "CartBook")
        let rebuilt = try NotesStore(folder: setup.folder, index: nil, calendar: setup.calendar) { setup.now }
        #expect(try await rebuilt.note(entry.id)?.text == "The $5 plan is done")
        #expect(try await rebuilt.withReminders().map(\.id) == [entry.id])
        #expect(try await setup.store.update("missing") { $0.text = "x" } == nil)
        let moved = try await setup.store.update(entry.id) { $0.id = "other"; $0.at = .distantPast }
        #expect(moved?.id == entry.id && moved?.at == entry.at)
        #expect(setup.file("2026-11-27.md")?.contains("Something else") == true)
    }

    @Test func aLearnedNoteStaysLearnedThroughChangesAndARebuild() async throws {
        let setup = Setup()
        try await setup.store.createProject("PMS")
        let learned = try await setup.store.add("Got a PMS update from Shiva", project: "PMS", learned: true)
        let told = try await setup.store.add("Call Rahul")
        #expect(learned.isLearned && !told.isLearned)
        let changed = try await setup.store.update(learned.id) { $0.reminder = "R-1" }
        #expect(changed?.isLearned == true)
        let rebuilt = try NotesStore(folder: setup.folder, index: nil, calendar: setup.calendar) { setup.now }
        #expect(try await rebuilt.note(learned.id)?.isLearned == true)
        #expect(try await rebuilt.note(told.id)?.isLearned == false)
        #expect(try await rebuilt.search("Shiva").first?.entry?.isLearned == true, "search keeps the mark too")
    }

    @Test func aNoteFromAnEarlierDayGoesOnThatDay() async throws {
        let setup = Setup()
        let monday = Day("2026-11-23")!.at(hour: 10, in: setup.calendar)
        try await setup.store.add("Fixed the notch bug", at: monday)
        #expect(setup.file("2026-11-23.md")?.contains("Fixed the notch bug") == true)
    }
}

struct OddNotesTests {
    @Test func aCommentInTheTextCantBreakTheLine() async throws {
        let setup = Setup()
        try await setup.store.createProject("CartBook")
        let entry = try await setup.store.add("see <!--- case {\"id\":\"x\"} -->", project: "CartBook", reminder: "R-1")
        #expect(!entry.text.contains("<!--"))
        let rebuilt = try NotesStore(folder: setup.folder, index: nil, calendar: setup.calendar) { setup.now }
        let again = try #require(try await rebuilt.note(entry.id))
        #expect(again == entry)
        #expect(try await rebuilt.note("x") == nil)
    }

    @Test func oddTextComesBackExactly() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("a --> b · c 🙂 café")
        let rebuilt = try NotesStore(folder: setup.folder, index: nil, calendar: setup.calendar) { setup.now }
        #expect(try await rebuilt.note(entry.id)?.text == "a --> b · c 🙂 café")
        #expect(try await rebuilt.search("cafe").map(\.id) == [entry.id])
    }

    @Test func emptyNotesAreRefused() async throws {
        let setup = Setup()
        await #expect(throws: NoteError.self) { try await setup.store.add(" \n\t ") }
        let entry = try await setup.store.add("Keep this")
        await #expect(throws: NoteError.self) { try await setup.store.update(entry.id) { $0.text = "\n" } }
        #expect(try await setup.store.note(entry.id)?.text == "Keep this")
    }

    @Test func aCopiedLineIsItsOwnNote() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("Paid rent")
        let url = setup.folder.appending(path: "2026-11-27.md")
        let file = try String(contentsOf: url, encoding: .utf8)
        try (file + file.split(separator: "\n").last! + "\n").write(to: url, atomically: true, encoding: .utf8)
        let found = try await setup.store.search("rent")
        #expect(Set(found.map(\.id)) == [entry.id, "2026-11-27.md-4"])
        #expect(try await setup.store.remove("2026-11-27.md-4")?.text == "Paid rent")
        #expect(try await setup.store.search("rent").map(\.id) == [entry.id])
    }

    @Test func aHandTypedLineThatMovedIsLeftAlone() async throws {
        let setup = Setup()
        let url = setup.folder.appending(path: "2026-11-27.md")
        let modified = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try "# Friday\n\n- buy milk\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        let id = try #require(try await setup.store.search("milk").first?.id)
        try "# Friday\n\n- call the bank\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        #expect(try await setup.store.remove(id) == nil)
        #expect(try await setup.store.update(id) { $0.text = "x" } == nil)
        #expect(setup.file("2026-11-27.md") == "# Friday\n\n- call the bank\n")
    }

    @Test func aChangedHandTypedLineKeepsIDsUnique() async throws {
        let setup = Setup()
        let url = setup.folder.appending(path: "2026-11-27.md")
        try "# Friday\n\n- buy milk\n".write(to: url, atomically: true, encoding: .utf8)
        let id = try #require(try await setup.store.search("milk").first?.id)
        try await setup.store.createProject("Home")
        try await setup.store.update(id) { $0.project = "Home" }
        let changed = try String(contentsOf: url, encoding: .utf8)
        try changed.replacing("\n\n", with: "\n\n- call the bank\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(5)], ofItemAtPath: url.path)
        let entries = try await setup.store.days(from: Day("2026-11-27")!, to: Day("2026-11-27")!).first?.entries ?? []
        #expect(entries.count == 2 && Set(entries.map(\.id)).count == 2)
        #expect(entries.first { $0.text == "buy milk" }?.project == "Home")
    }

    @Test func windowsLineEndingsCanBeChangedAndRemoved() async throws {
        let setup = Setup()
        let url = setup.folder.appending(path: "2026-11-27.md")
        try "# Friday\r\n\r\n- 09:00 · Paid rent <!-- case {\"id\":\"a\"} -->\r\n- buy milk\r\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(try await setup.store.update("a") { $0.text = "Paid the rent" }?.text == "Paid the rent")
        #expect(try await setup.store.remove("2026-11-27.md-4")?.text == "buy milk")
        let file = try #require(setup.file("2026-11-27.md"))
        #expect(file.contains("Paid the rent") && !file.contains("milk"))
        try await setup.store.add("After")
        #expect(try await setup.store.search("after").count == 1)
    }
}

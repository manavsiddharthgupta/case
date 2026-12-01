import Foundation
@testable import Notes
import Testing

/// A store in a fresh folder with a clock the test moves by hand.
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
            id: "a1b2c3d4", at: Day("2026-11-27")!.at(hour: 14, minute: 5, in: calendar), text: "Bought IndiGo BLR → DEL · ₹6,240",
            record: Record(kind: "purchase", happens: Day("2026-12-12"), amount: Decimal(string: "6240.50"), currency: "INR", merchant: "IndiGo"),
            source: "Chrome — IndiGo",
            file: NoteFile(path: "~/Downloads/IndiGo ticket.pdf", covers: Day("2026-12-12")! ... Day("2026-12-12")!),
            link: URL(string: "https://www.goindigo.in/booking?pnr=X7K2LM")
        )
        let line = NoteLine.text(of: entry, in: calendar)
        #expect(line.hasPrefix("- 14:05 · Bought"))
        #expect(NoteLine.entries(in: line, day: Day("2026-11-27")!, name: "x.md", calendar: calendar) == [entry])
    }

    @Test func handTypedLinesAreNotesToo() {
        let file = "# Friday\n\n- called the bank\nPick up keys\n- 09:30 · Standup moved to 10"
        let entries = NoteLine.entries(in: file, day: Day("2026-11-27")!, name: "2026-11-27.md", calendar: calendar)
        #expect(entries.map(\.text) == ["called the bank", "Pick up keys", "Standup moved to 10"])
        #expect(entries.map(\.id) == ["2026-11-27.md-3", "2026-11-27.md-4", "2026-11-27.md-5"])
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

    @Test func recordsByNotedOrHappeningDate() async throws {
        let setup = Setup()
        try await setup.store.add("Booked flight to Delhi", record: Record(kind: "booking", happens: Day("2026-12-12"), amount: 6240, currency: "INR", merchant: "IndiGo"))
        try await setup.store.add("Groceries", record: Record(kind: "purchase", amount: Decimal(string: "899.50"), currency: "INR", merchant: "BigBasket"))
        let november = RecordFilter(from: Day("2026-11-01"), to: Day("2026-11-30"))
        #expect(try await setup.store.records(november).count == 2)
        var happening = november
        happening.byHappening = true
        #expect(try await setup.store.records(happening).map(\.text) == ["Groceries"])
        #expect(try await setup.store.records(RecordFilter(merchant: "indigo")).first?.record?.amount == 6240)
        #expect(try await setup.store.records(RecordFilter(kind: "Purchase")).first?.record?.amount == Decimal(string: "899.50"))
    }

    @Test func plansAreEventsNotTasks() async throws {
        let setup = Setup()
        try await setup.store.add("Travelling all day Saturday 28 Nov", record: Record(kind: "event", happens: Day("2026-11-28")))
        try await setup.store.add("Call the CA on Saturday 28 Nov", record: Record(kind: "task", happens: Day("2026-11-28")))
        let saturday = RecordFilter(from: Day("2026-11-28"), to: Day("2026-11-28"), byHappening: true)
        #expect(try await setup.store.records(saturday).count == 2)
        var tasks = saturday
        tasks.kind = "task"
        #expect(try await setup.store.records(tasks).map(\.text) == ["Call the CA on Saturday 28 Nov"])
    }

    @Test func daysComeWithFreshSummariesOnly() async throws {
        let setup = Setup()
        try await setup.store.add("Worked on Case")
        setup.move(to: "2026-11-28", hour: 9)
        await setup.store.endOfDay { _ in "Worked on Case." }
        #expect(try await setup.store.days(from: Day("2026-11-27")!, to: Day("2026-11-28")!).map(\.summary) == ["Worked on Case."])

        // A line added to that day later makes its summary stale until the next run.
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

        // Before 11 pm the day isn't over.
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

/// A note about a file remembers where the file is and the days it covers, and is found by those days.
struct FileNoteTests {
    private let statement = NoteFile(path: "~/Downloads/gpay.pdf", covers: Day("2026-08-01")! ... Day("2026-10-31")!)

    @Test func aNoteRemembersItsFileAfterARebuild() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("GPay statement, 1 Aug to 31 Oct 2026", file: statement)
        let line = try #require(setup.file("2026-11-27.md")?.split(separator: "\n").last)
        for fact in [#""path":"~/Downloads/gpay.pdf""#, #""from":"2026-08-01""#, #""to":"2026-10-31""#] { #expect(line.contains(fact)) }
        let rebuilt = try NotesStore(folder: setup.folder, index: nil, calendar: setup.calendar) { setup.now }
        #expect(try await rebuilt.note(entry.id)?.file == statement)
    }

    @Test func filesAreFoundByTheDaysTheyCover() async throws {
        let setup = Setup()
        try await setup.store.add("GPay statement", file: statement)
        try await setup.store.add("Airtel bill", file: NoteFile(path: "~/Downloads/airtel.pdf"))
        try await setup.store.add("Priya's birthday is 4 March")
        let texts = { (from: String?, to: String?) in
            try await setup.store.files(from: from.flatMap(Day.init), to: to.flatMap(Day.init)).map(\.text)
        }
        #expect(try await texts("2026-10-01", "2026-10-31") == ["GPay statement"])
        #expect(try await texts("2026-10-31", "2026-11-05") == ["GPay statement"], "an overlap is enough")
        #expect(try await texts("2026-11-01", "2026-11-27") == ["Airtel bill"], "a file with no period goes by when it came")
        #expect(try await texts("2026-07-01", "2026-07-31").isEmpty)
        #expect(try await texts(nil, nil) == ["GPay statement", "Airtel bill"])
    }

    @Test(arguments: [("2026-10-31", "2026-08-01"), ("2026-08-01", "soon"), ("2026-08-01", "")])
    func aBrokenPeriodIsLeftOut(from: String, to: String) {
        #expect(NoteFile.covering(from: from, to: to) == nil)
    }
}

private final class Counter: @unchecked Sendable {
    private(set) var count = 0
    func add() { count += 1 }
}

/// Notes saved from a web page keep its link.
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

/// A noted file that moved: its note points to the new place, and nothing else in the line changes.
struct MovedFileTests {
    @Test func theNoteKeepsEverythingButThePath() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "moved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = try NotesStore(folder: folder, index: nil)
        let record = Record(kind: "bill", happens: Day("2026-12-10"), amount: 649, currency: "INR", merchant: "Airtel", category: "bills")
        let entry = try await notes.add("Airtel bill, ₹649, due 10 Dec", record: record, source: "Downloads — airtel_bill.pdf",
                                        file: NoteFile(path: "~/Downloads/airtel_bill.pdf"))
        let name = try #require(FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasSuffix(".md") })
        let before = try String(contentsOf: folder.appending(path: name), encoding: .utf8)

        let moved = try #require(try await notes.moveFile(of: entry.id, to: "~/Documents/Bills/Airtel Dec 2026.pdf"))
        let after = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
        #expect(after == before.replacingOccurrences(of: "~/Downloads/airtel_bill.pdf\"", with: "~/Documents/Bills/Airtel Dec 2026.pdf\""))
        #expect(moved.file?.path == "~/Documents/Bills/Airtel Dec 2026.pdf")
        #expect(try await notes.note(entry.id)?.file?.path == "~/Documents/Bills/Airtel Dec 2026.pdf")
        #expect(try await notes.note(entry.id)?.record == record)
    }

    @Test func aNoteWithoutAFileIsLeftAlone() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "moved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = try NotesStore(folder: folder, index: nil)
        let entry = try await notes.add("Priya's birthday is 4 March")
        #expect(try await notes.moveFile(of: entry.id, to: "~/a.pdf") == nil)
    }
}

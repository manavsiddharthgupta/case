import Brain
import CaseCore
import Foundation
@testable import Notes
@testable import Tools
import Testing

struct NoteToolsTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func entry(_ id: String, _ text: String, _ record: Record? = nil, day: String = "2026-11-27") -> Entry {
        Entry(id: id, at: Day(day)!.at(hour: 14, minute: 5, in: calendar), text: text, record: record)
    }

    @Test func laterNotesGoUnderTheNoteTheyMayUpdateAndAreWrittenOnce() {
        let schema = entry("a", "Redesign the schema", Record(kind: "task"), day: "2026-12-03")
        let migration = entry("b", "Write the migration", Record(kind: "task"), day: "2026-12-03")
        let done = entry("c", "Schema and migration are done", day: "2026-12-05")
        let later = LaterNotes(["a": [done], "b": [done]], calendar: calendar)

        let lines = NoteTools.summary(of: [schema, migration], groupedBy: nil, calendar: calendar, later: later).split(separator: "\n")
        #expect(lines[1].hasPrefix("[a] "))
        #expect(lines[2].contains("later note, maybe an update: [c] Sat, 5 Dec"))
        #expect(lines[2].contains("Schema and migration are done"))
        #expect(lines[3].hasPrefix("[b] "))
        #expect(lines[4].hasSuffix("[c] (written out above)"))
        #expect(lines[5].hasPrefix("Total: "))
    }

    @Test func totalsKeepCurrenciesApart() {
        let records = [
            entry("a", "Flight", Record(kind: "booking", amount: 6240, currency: "INR", merchant: "IndiGo")),
            entry("b", "Groceries", Record(kind: "purchase", amount: Decimal(string: "899.50"), currency: "INR", merchant: "BigBasket")),
            entry("c", "Claude", Record(kind: "payment", amount: 20, currency: "USD", merchant: "Anthropic")),
            entry("d", "Call the bank", Record(kind: "task")),
        ]
        let text = NoteTools.summary(of: records, groupedBy: "kind", calendar: calendar)
        let total = text.split(separator: "\n").first { $0.hasPrefix("Total: ") } ?? ""
        #expect(total.contains("7,139.50"))
        #expect(total.contains("20.00"))
        #expect(text.hasPrefix("4 records:\n"))
        #expect(text.contains("- task: no amounts (1)"))
    }

    @Test func incomeIsNeverAddedToSpending() {
        let records = [
            entry("a", "Groceries", Record(kind: "purchase", amount: 1000, currency: "INR")),
            entry("b", "Salary", Record(kind: "income", amount: 85000, currency: "INR")),
        ]
        let text = NoteTools.summary(of: records, groupedBy: "kind", calendar: calendar)
        #expect(text.contains("Total: ₹1,000.00; income ₹85,000.00"))
        #expect(text.contains("- income: income ₹85,000.00 (1)"))
        #expect(text.contains("- purchase: ₹1,000.00 (1)"))
    }

    @Test func fileNotesSayWhereTheFileIsAndWhatItCovers() {
        var statement = entry("s1", "GPay statement, Aug to Oct 2026")
        statement.file = NoteFile(path: "~/Downloads/gpay.pdf", covers: Day("2026-08-01")! ... Day("2026-10-31")!)
        #expect(NoteTools.line(statement, withDay: false, calendar: calendar)
            .hasSuffix(" · GPay statement, Aug to Oct 2026 · file ~/Downloads/gpay.pdf, covers 2026-08-01 to 2026-10-31"))
        var bill = entry("b1", "Airtel bill")
        bill.file = NoteFile(path: "~/Downloads/airtel.pdf")
        #expect(NoteTools.line(bill, withDay: false, calendar: calendar).hasSuffix(" · Airtel bill · file ~/Downloads/airtel.pdf"))
    }

    @Test func addingUpKeepsPaidAndReceivedApart() {
        let text = Counted.summary(of: [
            Counted(what: "Swiggy, 5 Oct", amount: Decimal(string: "412.50")!, currency: "INR", direction: .paid),
            Counted(what: "Airtel, 3 Oct", amount: 649, currency: "INR", direction: .paid),
            Counted(what: "From Rahul, 12 Oct", amount: 2000, currency: "INR", direction: .received),
            Counted(what: "Netflix", amount: 15, currency: "USD", direction: .paid),
        ])
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.prefix(5) == ["Paid: ₹1,061.50 + \(NoteTools.money(15, "USD")!) (3)", "Received: ₹2,000.00 (1)", "", "Counted:", "- Swiggy, 5 Oct · paid ₹412.50"])
        #expect(lines.count == 8)
    }

    @Test func amountsComeAsNumbersOrText() {
        #expect(Counted(["what": "Swiggy", "amount": "₹1,299.00", "direction": "paid"])?.amount == 1299)
        #expect(Counted(["what": "Swiggy", "amount": .number(412.5), "direction": "paid", "currency": "inr"])?.currency == "INR")
        #expect(Counted(["what": "Swiggy", "amount": .number(412), "direction": "spent"]) == nil)
        #expect(Counted(["what": "Swiggy", "direction": "paid"]) == nil)
        #expect(Counted(["what": "Refund", "amount": .number(-250), "direction": "received"])?.amount == 250)
    }

    @Test func linesCarryIdsAndRecordDetails() {
        let line = NoteTools.line(
            entry("a1b2c3d4", "Booked a flight to Delhi", Record(kind: "booking", happens: Day("2026-12-12"), merchant: "IndiGo")),
            withDay: false, calendar: calendar
        )
        #expect(line.hasPrefix("[a1b2c3d4] "))
        #expect(line.hasSuffix("· Booked a flight to Delhi (booking · IndiGo · happens 12 Dec)"))
    }
}

struct PageLinkTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "page-link-\(UUID().uuidString)")

    private actor Asked {
        var count = 0
        func add() { count += 1 }
    }

    private func save(_ input: JSON, page: String?) async throws -> (reply: Tool.Result, note: Entry?, asked: Int) {
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = try NotesStore(folder: folder, index: nil)
        let asked = Asked()
        let tools = NoteTools.all(notes: notes) {
            await asked.add()
            return page.flatMap(URL.init(string:))
        }
        let reply = try await #require(tools.first { $0.name == "add_note" }).run(input)
        let id = reply.text.firstMatch(of: /\[([0-9a-f]{8})\]/).map { String($0.output.1) } ?? ""
        return (reply, try await notes.note(id), await asked.count)
    }

    @Test func aNoteAboutThePageKeepsItsCleanLink() async throws {
        let saved = try await save(["text": "How UPI works: NPCI runs it", "from_page": true], page: "https://razorpay.com/blog/upi?utm_source=x")
        #expect(saved.note?.link?.absoluteString == "https://razorpay.com/blog/upi")
        #expect(saved.reply.text.contains("The page's link was saved"))
        let line = NoteTools.line(try #require(saved.note), withDay: false, calendar: .current)
        #expect(line.hasSuffix("· link https://razorpay.com/blog/upi"))
    }

    @Test func aNoteNotAboutThePageNeverAsksForIt() async throws {
        let saved = try await save(["text": "Priya's birthday is 4 March"], page: "https://youtube.com/watch?v=x")
        #expect(saved.note != nil && saved.note?.link == nil)
        #expect(saved.asked == 0)
        #expect(!saved.reply.text.contains("link"))
    }

    @Test(arguments: [nil, "chrome://newtab/", "file:///Users/me/a.pdf"])
    func withNoWebPageTheNoteIsSavedWithoutALink(_ page: String?) async throws {
        let saved = try await save(["text": "Remember this", "from_page": true], page: page)
        #expect(saved.note != nil && saved.note?.link == nil)
        #expect(saved.reply.text.contains("No link was saved"))
        #expect(!saved.reply.isError)
    }
}

struct GoneFileLineTests {
    @Test func aGoneFileIsMarked() {
        let entry = Entry(id: "a1b2c3d4", at: .now, text: "Spend plan v1.1", file: NoteFile(path: "~/Downloads/plan.docx"))
        let line = NoteTools.line(entry, withDay: false, calendar: .current, gone: ["a1b2c3d4"])
        #expect(line.hasSuffix("· file ~/Downloads/plan.docx (not there anymore: moved or deleted; say so, don't give this path as where it is)"))
        #expect(!NoteTools.line(entry, withDay: false, calendar: .current).contains("not there"))
    }

    @Test func onlyFilesThatAreMissingCountAsGone() {
        let here = Entry(id: "here0001", at: .now, text: "Readme", file: NoteFile(path: NSHomeDirectory() + "/Developer/case/README.md"))
        let away = Entry(id: "away0001", at: .now, text: "Old", file: NoteFile(path: "~/Downloads/case-gone-\(UUID().uuidString).pdf"))
        let plain = Entry(id: "note0001", at: .now, text: "Priya's birthday")
        #expect(NoteTools.gone([here, away, plain]) == ["away0001"])
    }
}

import Brain
import CaseCore
import Foundation
import Hands
@testable import Notes
@testable import Tools
import Testing

struct NoteToolsTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func entry(_ id: String, _ text: String, day: String = "2026-11-27", project: String? = nil, reminder: String? = nil) -> Entry {
        Entry(id: id, at: Day(day)!.at(hour: 14, minute: 5, in: calendar), text: text, project: project, reminder: reminder)
    }

    @Test func laterNotesGoUnderTheNoteTheyMayUpdateAndAreWrittenOnce() {
        let schema = entry("a", "Redesign the schema", day: "2026-12-03")
        let migration = entry("b", "Write the migration", day: "2026-12-03")
        let done = entry("c", "Schema and migration are done", day: "2026-12-05")
        var later = LaterNotes(["a": [done], "b": [done]], calendar: calendar)
        let lines = [schema, migration].flatMap { later.under(NoteTools.line($0, withDay: true, calendar: calendar), $0).split(separator: "\n") }
        #expect(lines[0].hasPrefix("[a] "))
        #expect(lines[1].contains("later note, maybe an update: [c] Sat, 5 Dec"))
        #expect(lines[1].contains("Schema and migration are done"))
        #expect(lines[2].hasPrefix("[b] "))
        #expect(lines[3].hasSuffix("[c] (written out above)"))
    }

    @Test func linesCarryTheProjectSourceAndToDo() {
        let item = AppleReminders.Item(id: "R-2", title: "Send the invoice", due: Day("2026-12-12")!.at(hour: 18, in: calendar), isRepeating: false)
        let line = NoteTools.line(entry("a1b2c3d4", "Send the invoice to Arjun", project: "CartBook", reminder: "R-1"),
                                  withDay: false, calendar: calendar, todos: ["a1b2c3d4": item])
        #expect(line.hasPrefix("[a1b2c3d4] "))
        #expect(line.contains("· Send the invoice to Arjun · project CartBook"))
        #expect(line.contains("· to-do, reminder [R-2] open, due Sat, 12 Dec"), "the reminder's id as it is now")
        let file = NoteTools.line(Entry(id: "f", at: .now, text: "Airtel bill", source: .file("airtel.pdf")), withDay: false, calendar: calendar)
        #expect(file.hasSuffix("· from the file airtel.pdf"))
        let unknown = NoteTools.line(entry("x", "Old to-do", reminder: "R-9"), withDay: false, calendar: calendar)
        #expect(unknown.hasSuffix("· to-do, reminder [R-9]"), "no state when Reminders can't say")
        let deleted = NoteTools.line(entry("x", "Old to-do", reminder: "R-9"), withDay: false, calendar: calendar, todos: [:])
        #expect(deleted.hasSuffix("· to-do, reminder [R-9] deleted from Reminders"))
        let noName = NoteTools.line(Entry(id: "f", at: .now, text: "A bill", source: .file("")), withDay: false, calendar: calendar)
        #expect(noName.hasSuffix("· from a file"))
    }
}

private func book(_ make: @escaping @Sendable (String, Date?, String) async throws -> String) -> ToDoBook {
    ToDoBook(state: { _ in [:] }, make: make, complete: { _ in })
}

final class ToDoNoteTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "todo-\(UUID().uuidString)")

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private actor Made {
        var calls: [(String, Date?, String)] = []
        func add(_ call: (String, Date?, String)) { calls.append(call) }
    }

    @Test func aToDoBecomesALinkedReminder() async throws {
        let notes = try NotesStore(folder: folder, index: nil)
        let made = Made()
        let tools = NoteTools.all(notes: notes, pageInFront: { nil }, todos: book { title, due, note in
            await made.add((title, due, note))
            return "R-7"
        })
        let add = try #require(tools.first { $0.name == "notes_add" })
        try await notes.createProject("CartBook")
        let reply = try await add.run(["text": "Send the invoice to Arjun by Friday", "project": "CartBook",
                                       "todo": ["title": "Send the invoice to Arjun", "due": "2099-12-12 18:00"]])
        #expect(reply.text.contains("It's a to-do in Reminders [R-7]."))
        let id = try #require(reply.text.firstMatch(of: /\[([0-9a-f]{8})\]/).map { String($0.output.1) })
        let call = try #require(await made.calls.first)
        #expect(call.0 == "Send the invoice to Arjun" && call.2 == id && call.1 != nil)
        #expect(try await notes.note(id)?.reminder == "R-7")

        let plain = try await add.run(["text": "Fixed the notch bug"])
        #expect(!plain.text.contains("to-do"))
        #expect(await made.calls.count == 1)
        #expect(try await add.run(["text": "x", "todo": ["title": "x", "due": "Friday"]]).isError)
    }

    @Test func aPastDueSavesNothing() async throws {
        let notes = try NotesStore(folder: folder, index: nil)
        let tools = NoteTools.all(notes: notes, pageInFront: { nil }, todos: book { _, _, _ in "R-1" })
        let reply = try await #require(tools.first { $0.name == "notes_add" }).run(["text": "Pay rent", "todo": ["title": "Pay rent", "due": "2020-01-01 09:00"]])
        #expect(reply.isError && reply.text.contains("already passed"))
        #expect(try await notes.search("rent").isEmpty)
    }

    @Test(arguments: ["", "  ", "\n\n", " \t\n"])
    func anEmptyNoteIsRefused(_ text: String) async throws {
        let notes = try NotesStore(folder: folder, index: nil)
        let reply = try await #require(NoteTools.all(notes: notes, pageInFront: { nil }).first { $0.name == "notes_add" }).run(["text": .string(text)])
        #expect(reply.isError)
    }

    @Test func aReminderThatFailsStillSavesTheNote() async throws {
        let notes = try NotesStore(folder: folder, index: nil)
        let tools = NoteTools.all(notes: notes, pageInFront: { nil }, todos: book { _, _, _ in throw AppleReminders.Failure.notAllowed })
        let reply = try await #require(tools.first { $0.name == "notes_add" }).run(["text": "Call the CA", "todo": ["title": "Call the CA"]])
        #expect(!reply.isError)
        #expect(reply.text.contains("The reminder wasn't made"))
    }

    @Test func aReminderThatCantBeLinkedIsStillMade() async throws {
        let notes = try NotesStore(folder: folder, index: nil)
        let tools = NoteTools.all(notes: notes, pageInFront: { nil }, todos: book { _, _, note in
            _ = try await notes.remove(note)
            return "R-3"
        })
        let reply = try await #require(tools.first { $0.name == "notes_add" }).run(["text": "Call the CA", "todo": ["title": "Call the CA"]])
        #expect(!reply.isError)
        #expect(reply.text.contains("A reminder was made in Reminders [R-3], but it couldn't be linked"))
        #expect(!reply.text.contains("wasn't made") && !reply.text.contains("It's a to-do"))
    }

    @Test func theRemovedToolsAreGone() {
        let names = Set(Toolbox.tools(notes: nil) { _ in false }.map(\.name))
        for gone in ["records", "add_up", "noted_files", "read_noted_file", "finish_task", "add_smart_reminder"] { #expect(!names.contains(gone)) }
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
        let tools = NoteTools.all(notes: notes, pageInFront: {
            await asked.add()
            return page.flatMap(URL.init(string:))
        }, todos: book { _, _, _ in "R-1" })
        let reply = try await #require(tools.first { $0.name == "notes_add" }).run(input)
        let id = reply.text.firstMatch(of: /\[([0-9a-f]{8})\]/).map { String($0.output.1) } ?? ""
        return (reply, try await notes.note(id), await asked.count)
    }

    @Test func aNoteAboutThePageKeepsItsCleanLink() async throws {
        let saved = try await save(["text": "How UPI works: NPCI runs it", "from_page": true], page: "https://razorpay.com/blog/upi?utm_source=x")
        #expect(saved.note?.link?.absoluteString == "https://razorpay.com/blog/upi")
        #expect(saved.reply.text.contains("The page's link was saved"))
        let line = NoteTools.line(try #require(saved.note), withDay: false, calendar: .current)
        #expect(line.hasSuffix("· from a web page https://razorpay.com/blog/upi"))
        #expect(saved.note?.source == .website)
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
        #expect(saved.note?.source == .chat)
        #expect(saved.reply.text.contains("No link was saved"))
        #expect(!saved.reply.isError)
    }
}


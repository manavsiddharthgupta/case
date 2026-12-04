import Foundation
@testable import Notes
import Testing

/// The questions under a fresh chat's box, from the user's notes.
struct NoteQuestionsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private let today = Day("2026-12-04")!

    private func note(_ text: String, daysAgo: Int = 0, kind: String? = nil, merchant: String? = nil, amount: Decimal? = nil,
                      due: Int? = nil, file: String? = nil) -> Entry {
        let at = today.adding(-daysAgo, in: calendar).at(hour: 10, in: calendar)
        let record = kind.map { Record(kind: $0, happens: due.map { today.adding($0, in: calendar) }, amount: amount, currency: "INR", merchant: merchant) }
        return Entry(id: UUID().uuidString, at: at, text: text, record: record, file: file.map { NoteFile(path: "~/Downloads/\($0)") })
    }

    private var notes: [Entry] {
        [
            note("Airtel postpaid bill", daysAgo: 1, kind: "bill", merchant: "Airtel", amount: 649, due: 3),
            note("Swiggy order", daysAgo: 2, kind: "purchase", merchant: "Swiggy", amount: 312),
            note("Swiggy order", daysAgo: 5, kind: "purchase", merchant: "Swiggy", amount: 455),
            note("Uber ride", daysAgo: 6, kind: "purchase", merchant: "Uber", amount: 220),
            note("Rent agreement for the flat", daysAgo: 9, file: "Rent agreement.pdf"),
        ]
    }

    @Test func builtFromTheRecords() {
        #expect(NoteQuestions.fallback(notes, today: today, calendar: calendar) == [
            "When is the Airtel bill due?", "How much did I spend at Swiggy?", "What's in Rent agreement?",
        ])
    }

    @Test func nothingDueOrSpentStillAsksAboutTheNotes() {
        let plain = [note("Idea for the trip to Goa"), note("Call the bank about the card", daysAgo: 2)]
        #expect(NoteQuestions.fallback(plain, today: today, calendar: calendar) == ["What did I save today?", "What did I save this week?"])
    }

    @Test func aBillAlreadyPastIsntAskedAbout() {
        let past = [note("Electricity bill", daysAgo: 20, kind: "bill", merchant: "Tata Power", amount: 1200, due: -10)]
        #expect(!NoteQuestions.fallback(past, today: today, calendar: calendar).contains { $0.contains("due") })
    }

    @Test func noNotesTeachesWhatCaseDoes() {
        #expect(NoteQuestions.fallback([], today: today, calendar: calendar) == NoteQuestions.starters)
        #expect(NoteQuestions.input([], today: today, calendar: calendar) == nil)
        let old = [note("Something from long ago", daysAgo: 60)]
        #expect(NoteQuestions.input(old, today: today, calendar: calendar) == nil, "only the last month is read")
    }

    @Test func claudeIsShownTheFactsAndTheDay() throws {
        let input = try #require(NoteQuestions.input(notes, today: today, calendar: calendar))
        #expect(input.hasPrefix("Today is Friday, 2026-12-04."))
        #expect(input.contains("Airtel postpaid bill (bill, Airtel, ₹649, on 2026-12-07)"))
        #expect(input.contains("file Rent agreement.pdf"))
        #expect(input.firstRange(of: "Airtel")! .lowerBound < input.firstRange(of: "Rent")!.lowerBound, "newest first")
    }

    @Test func aBillDueLaterIsShownEvenFromLongAgo() throws {
        let early = [note("Insurance renewal", daysAgo: 50, kind: "bill", merchant: "HDFC Ergo", amount: 9000, due: 10)]
        let input = try #require(NoteQuestions.input(early, today: today, calendar: calendar))
        #expect(input.contains("Insurance renewal"))
    }

    @Test func secretsArentSentToClaude() throws {
        let input = try #require(NoteQuestions.input([note("Wifi password: hunter2secret")], today: today, calendar: calendar))
        #expect(!input.contains("hunter2secret"))
    }

    @Test func readsClaudesAnswer() {
        #expect(NoteQuestions.parse("""
            Here you go:
            - When is the Airtel bill due?
            - "How much did I spend on Swiggy?"
            - What does my rent agreement say about notice?
            - What's in the Goa plan?
            - One too many?
            """) == ["When is the Airtel bill due?", "How much did I spend on Swiggy?", "What's in the Goa plan?", "One too many?"],
            "a question too long for the row is dropped")
        #expect(NoteQuestions.parse("1. What's due Friday?\n2) What's due Friday?\n3. Where did my money go?")
            == ["What's due Friday?", "Where did my money go?"], "numbered lines work, and a repeat is dropped")
        #expect(NoteQuestions.parse("Sorry, I can't help with that.").isEmpty)
    }

    @Test func askingFallsBackWhenClaudeCant() async {
        #expect(await NoteQuestions.ask("notes", using: { _, _ in throw CancellationError() }) == nil)
        #expect(await NoteQuestions.ask("notes", using: { _, _ in "Nothing to ask." }) == nil)
        let five = "- What's due Friday?\n- Any plans Friday?\n- What's on Friday?\n- Who's free Friday?\n- Why Friday?"
        #expect(await NoteQuestions.ask("Today is Friday", using: { _, _ in five })?.count == 3, "three at most are kept")
        #expect(await NoteQuestions.ask("Today is Friday", using: { _, _ in "- What's due Friday?" }) == ["What's due Friday?"])
    }

    @Test func keptUntilTheNotesChange() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "note-questions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(NoteQuestions.Kept.load(from: url) == nil)
        NoteQuestions.Kept(for: "notes one", questions: ["What's due Friday?"]).save(to: url)
        let kept = try #require(NoteQuestions.Kept.load(from: url))
        #expect(kept.questions == ["What's due Friday?"])
        #expect(kept.isFor("notes one"))
        #expect(!kept.isFor("notes two"))
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("notes one"), "the notes aren't copied into it")
    }
}

extension NoteQuestionsTests {
    @Test func cardNumbersArentSentToClaude() throws {
        let input = try #require(NoteQuestions.input([note("Card 4111 1111 1111 1111 for the Amazon order")], today: today, calendar: calendar))
        #expect(!input.contains("4111 1111 1111 1111"))
    }
}

extension NoteQuestionsTests {
    @Test func aQuestionNamingSomethingNotInTheNotesIsDropped() async {
        let input = "Today is Friday, 2026-12-04.\n- 2026-12-03 CartRoute schema redesign (task, on 2026-12-04)\n- 2026-12-01 MSMELabh spend plan (file MSMELabh plan.pdf)"
        #expect(!NoteQuestions.isAbout("When is the Airtel bill due?", in: input))
        #expect(NoteQuestions.isAbout("Where is CartRoute at?", in: input))
        #expect(NoteQuestions.isAbout("What's in the MSMELabh plan?", in: input))
        #expect(NoteQuestions.isAbout("What did I save today?", in: input), "the first word and I aren't names")
        let answer = "- When is the Airtel bill due?\n- Where is CartRoute at?"
        #expect(await NoteQuestions.ask(input, using: { _, _ in answer }) == ["Where is CartRoute at?"])
    }

    @Test func missingOnesAreFilledFromTheRecords() {
        #expect(NoteQuestions.toppedUp(["Where is CartRoute at?"], with: ["What's due this week?", "where is cartroute at?", "What did I save today?"])
            == ["Where is CartRoute at?", "What's due this week?", "What did I save today?"])
    }

    @Test func aTaskDueSoonAsksWhatsDue() {
        let tasks = [note("Finish the CartRoute schema", daysAgo: 1, kind: "task", due: 0)]
        #expect(NoteQuestions.fallback(tasks, today: today, calendar: calendar).first == "What's due this week?")
    }
}

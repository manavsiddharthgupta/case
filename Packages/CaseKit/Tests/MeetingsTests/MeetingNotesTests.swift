import Foundation
@testable import Meetings
import Testing

struct MeetingNotesTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private var thursday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))! }

    private func line(_ side: TranscriptLine.Side, _ start: Double, _ text: String, end: Double? = nil, speaker: String? = nil) -> TranscriptLine {
        TranscriptLine(side: side, start: start, end: end ?? start + 3, text: text, speaker: speaker)
    }

    private let record: MeetingRecord

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let thursday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))!
        record = MeetingRecord(kind: .call, app: "Zoom", started: thursday, ended: thursday.addingTimeInterval(12 * 60))
    }

    private var lines: [TranscriptLine] {
        [line(.them, 5, "Hi, this is Sorab from the PMS team.", speaker: "Speaker 1"),
         line(.them, 9, "We will send the login API details by Friday.", speaker: "Speaker 1"),
         line(.you, 14, "Great, I'll replace the Supabase login next week."),
         line(.them, 20, "Priya will check the cart route migration before Monday.", speaker: "Speaker 2")]
    }

    // MARK: What Claude is shown

    @Test func theInputSaysWhatAndWhenAndWhoSaidWhat() throws {
        let input = try #require(NotesWriter.input(record, lines: lines, calendar: calendar))
        #expect(input.contains("A Zoom call"))
        #expect(input.contains("Friday 2026-12-04 at 10:00"))
        #expect(input.contains("12 min"))
        #expect(input.contains("[0:05] Speaker 1: Hi, this is Sorab"))
        #expect(input.contains("[0:14] You: Great"))
        #expect(input.contains("told apart by their voices"))
    }

    @Test func nothingSaidIsNoInput() {
        #expect(NotesWriter.input(record, lines: [], calendar: calendar) == nil)
        #expect(NotesWriter.input(record, lines: [line(.you, 3, "   ")], calendar: calendar) == nil)
    }

    @Test func whatTheUserAskedCaseIsLeftOut() throws {
        var record = record
        record.asides = [30 ... 36]
        let input = try #require(NotesWriter.input(record, lines: lines + [line(.you, 31, "What's on my calendar today?")], calendar: calendar))
        #expect(!input.contains("calendar today"))
    }

    @Test func secretsAreHidden() throws {
        let input = try #require(NotesWriter.input(record, lines: [line(.them, 5, "The wifi password is hunter2plus")],
                                                   calendar: calendar))
        #expect(!input.contains("hunter2plus"))
    }

    // MARK: Claude's answer

    private var transcript: String { NotesWriter.input(record, lines: lines, calendar: calendar)! }

    @Test func notesAreReadFromTheAnswer() throws {
        let answer = """
            Here are the notes:
            ```json
            {"title": "PMS login API sync", "summary": "The PMS team sends the login API details by Friday.",
             "sections": [{"heading": "Login API", "points": ["Details come **Friday**", ""]}, {"heading": "", "points": ["dropped"]}],
             "actions": [{"text": "Send the login API details", "owner": "Sorab", "when": "by Friday", "due": "2026-12-05"},
                         {"text": "Replace the Supabase login", "owner": "You", "when": "next week", "due": null},
                         {"text": "Check the cart route migration", "owner": "Rahul", "when": "before Monday", "due": "2026-12-07T15:30"}],
             "speakers": {"Speaker 1": "Sorab", "Speaker 2": "Priya", "Speaker 3": "Amit"}}
            ```
            """
        let notes = try #require(NotesWriter.parse(answer, transcript: transcript, meetingStart: thursday, calendar: calendar))
        #expect(notes.title == "PMS login API sync")
        #expect(notes.sections == [MeetingNotes.Section(heading: "Login API", points: ["Details come Friday"])])
        #expect(notes.actions.map(\.owner) == ["Sorab", "You", nil], "Rahul was never mentioned")
        #expect(notes.actions[0].due == calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 9)))
        #expect(notes.actions[1].due == nil)
        #expect(notes.actions[2].due == calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15, minute: 30)))
        #expect(notes.speakers == ["Speaker 1": "Sorab", "Speaker 2": "Priya"], "nobody was Speaker 3")
    }

    @Test func onlyTheMostImportantActionsAreKept() throws {
        let actions = (1 ... 9).map { #"{"text": "Do thing \#($0)"}"# }.joined(separator: ", ")
        let answer = #"{"title": "Cart work", "summary": "Lots to do.", "actions": [\#(actions)]}"#
        let notes = try #require(NotesWriter.parse(answer, transcript: transcript, meetingStart: thursday, calendar: calendar))
        #expect(notes.actions.map(\.text) == ["Do thing 1", "Do thing 2", "Do thing 3", "Do thing 4"], "the first, most important, four")
    }

    @Test func anAnswerWithoutNotesIsNil() {
        #expect(NotesWriter.parse("Sorry, I can't help with that.", transcript: transcript, meetingStart: thursday) == nil)
        #expect(NotesWriter.parse(#"{"title": "", "summary": "x"}"#, transcript: transcript, meetingStart: thursday) == nil)
        #expect(NotesWriter.parse(#"{"title": "x"}"#, transcript: transcript, meetingStart: thursday) == nil)
    }

    @Test func aBadPartIsDroppedNotTheNotes() throws {
        let answer = #"{"title": "Sync", "summary": "Done.", "sections": "none", "actions": [{"text": "Ship it"}], "speakers": {"Speaker 1": null}}"#
        let notes = try #require(NotesWriter.parse(answer, transcript: transcript, meetingStart: thursday, calendar: calendar))
        #expect(notes.sections.isEmpty)
        #expect(notes.actions.map(\.text) == ["Ship it"])
        #expect(notes.speakers.isEmpty)
    }

    @Test func daysAreCheckedAgainstTheMeeting() {
        #expect(NotesWriter.due("2026-12-03", after: thursday, calendar: calendar) == nil, "the day before the meeting")
        #expect(NotesWriter.due("2026-12-04", after: thursday, calendar: calendar) != nil, "the meeting's own day")
        #expect(NotesWriter.due("2026-02-31", after: thursday, calendar: calendar) == nil, "no such day")
        #expect(NotesWriter.due("Friday", after: thursday, calendar: calendar) == nil)
        #expect(NotesWriter.due(nil, after: thursday, calendar: calendar) == nil)
    }

    @Test func ownersAreOnlyPeopleTheMeetingNamed() {
        let said = transcript.lowercased()
        #expect(NotesWriter.owner("you", in: said) == "You")
        #expect(NotesWriter.owner("Priya", in: said) == "Priya")
        #expect(NotesWriter.owner("Priya Sharma", in: said) == nil, "a surname nobody said")
        #expect(NotesWriter.owner("null", in: said) == nil)
        #expect(NotesWriter.owner(nil, in: said) == nil)
    }

    // MARK: Writing

    @Test func aSecondTryFollowsAnUnreadableAnswer() async throws {
        let tries = Counter()
        let notes = try await NotesWriter.write(record, lines: lines, calendar: calendar) { _, _ in
            await tries.add() == 1 ? "not json" : #"{"title": "PMS sync", "summary": "Details by Friday."}"#
        }
        #expect(notes.title == "PMS sync")
        #expect(await tries.count == 2)
    }

    @Test func twoFailuresAreAnError() async {
        await #expect(throws: NotesWriter.Failure.unreadable) {
            try await NotesWriter.write(record, lines: lines, calendar: calendar) { _, _ in "nope" }
        }
        await #expect(throws: NotesWriter.Failure.nothingSaid) {
            try await NotesWriter.write(record, lines: [], calendar: calendar) { _, _ in "{}" }
        }
    }

    // MARK: Keeping

    @Test func notesAndRewrittenLinesAreKept() throws {
        let store = MeetingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.folder) }
        try store.create(record)
        for line in lines { try store.append(line, to: record.id) }
        #expect(store.waitingForNotes().map(\.id) == [record.id])

        let notes = MeetingNotes(title: "Sync", summary: "Done.", actions: [.init(text: "Ship", due: thursday)])
        try store.saveNotes(notes, of: record.id)
        #expect(store.notes(record.id) == notes)
        #expect(store.waitingForNotes().isEmpty)

        var relabelled = lines
        relabelled[0].speaker = "Speaker 9"
        try store.replaceLines(relabelled, of: record.id)
        #expect(store.lines(record.id) == relabelled)
    }

    @Test func aSideReadAgainReplacesOnlyItsOwnLinesInThatStretch() async throws {
        let store = MeetingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.folder) }
        try store.create(record)
        let before = [
            TranscriptLine(side: .them, start: 2, end: 4, text: "early"),
            TranscriptLine(side: .you, start: 12, end: 13, text: "mine"),
            TranscriptLine(side: .them, start: 14, end: 15, text: "half heard"),
            TranscriptLine(side: .them, start: 60.2, end: 61, text: "next stretch"),
            TranscriptLine(side: .them, start: 80, end: 82, text: "after"),
        ]
        for line in before { try store.append(line, to: record.id) }
        let writer = LineWriter(store: store)
        let fresh = [TranscriptLine(side: .them, start: 11, end: 13, text: "whole"), TranscriptLine(side: .them, start: 20, end: 22, text: "sentences")]
        await writer.replace(.them, from: 10, to: 60, with: fresh, in: record.id)
        #expect(store.lines(record.id).map(\.text) == ["early", "whole", "mine", "sentences", "next stretch", "after"])
    }

    // MARK: After

    @Test func aReminderIsForWhenItWasSaidOrTheNextMorning() {
        let tenAM = thursday
        let friday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 15))!
        #expect(MeetingNotes.Action(text: "Send it", due: friday).reminderDate(now: tenAM, calendar: calendar) == friday)
        let tomorrowNine = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 9))!
        #expect(MeetingNotes.Action(text: "Send it").reminderDate(now: tenAM, calendar: calendar) == tomorrowNine, "no time said")
        #expect(MeetingNotes.Action(text: "Send it", due: tenAM.addingTimeInterval(-60)).reminderDate(now: tenAM, calendar: calendar)
            == tomorrowNine, "already past")
        let earlyMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 7))!
        #expect(MeetingNotes.Action(text: "Send it").reminderDate(now: earlyMorning, calendar: calendar)
            == calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9)), "9 the same morning, before it")
    }

    @Test func onlySomeoneElsesActionsLoseTheirRemind() {
        #expect(MeetingNotes.Action(text: "x", owner: "Priya").isSomeoneElses)
        #expect(!MeetingNotes.Action(text: "x", owner: MeetingNotes.Action.you).isSomeoneElses)
        #expect(!MeetingNotes.Action(text: "x").isSomeoneElses, "nobody named: it may be the user's")
    }

    @Test func aMeetingIsAtLeastAMinuteLong() {
        #expect(record.minutes() == 12)
        let short = MeetingRecord(kind: .room, started: thursday, ended: thursday.addingTimeInterval(20))
        #expect(short.minutes() == 1)
    }

    @Test func linesAreReadWithTheNamesTheNotesFound() {
        let notes = MeetingNotes(title: "x", summary: "y", speakers: ["Speaker 1": "Sorab"])
        let readable = Transcript.readable(lines, of: record, notes: notes)
        #expect(readable.map(\.who) == ["Sorab", "Sorab", "You", "Speaker 2"])
        #expect(TranscriptLine(side: .room, start: 0, end: 1, text: "Hi").who == "Someone")
    }

    // MARK: Speakers

    @Test func eachLineGetsTheVoiceItOverlapsMost() {
        let segments = [Speakers.Segment(speaker: "S2", start: 4, end: 13), Speakers.Segment(speaker: "S1", start: 19, end: 24),
                        Speakers.Segment(speaker: "S2", start: 23.5, end: 30)]
        let plain = lines.map { var line = $0; line.speaker = nil; return line }
        let labelled = Speakers.label(plain, side: .them, segments: segments)
        #expect(labelled.map(\.speaker) == ["Speaker 1", "Speaker 1", nil, "Speaker 2"], "numbered in the order they first speak; the user's line untouched")
    }

    @Test func oneVoiceIsLeftAsItWas() {
        let plain = lines.map { var line = $0; line.speaker = nil; return line }
        let labelled = Speakers.label(plain, side: .them, segments: [Speakers.Segment(speaker: "S1", start: 0, end: 60)])
        #expect(labelled == plain)
    }

    @Test func soundFilesArePlacedOnTheMeetingsClock() {
        #expect(Speakers.start(of: "them-11340.caf", side: .them) == 11.34)
        #expect(Speakers.start(of: "you-0.caf", side: .them) == nil)
        #expect(Speakers.start(of: "them-notes.txt", side: .them) == nil)

        var audio: [Float] = []
        Speakers.place([1, 1], at: 2 / Speakers.sampleRate, in: &audio)
        #expect(audio == [0, 0, 1, 1])
        Speakers.place([2, 2, 2], at: 3 / Speakers.sampleRate, in: &audio)
        #expect(audio == [0, 0, 1, 2, 2, 2])
    }
}

private actor Counter {
    var count = 0
    func add() -> Int {
        count += 1
        return count
    }
}

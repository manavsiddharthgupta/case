import Foundation
import Testing
@testable import Meetings

struct NotesChangeTests {
    let start = Date(timeIntervalSince1970: 1_796_360_400)
    let notes = MeetingNotes(
        title: "Cardbook analytics", summary: "PostHog is in Cardbook.",
        sections: [.init(heading: "Cardbook", points: ["Events on Cardbook buttons"])],
        actions: [.init(id: "a1", text: "Make two Cardbook email templates", owner: "You", when: "Monday", reminderID: "r1")])
    let transcript = "[0:05] Them: The Cartbook events are in PostHog."

    @Test func aFixChangesTheNotesAndKeepsReminders() throws {
        let answer = """
            {"reply": "Changed Cardbook to Cartbook in 3 places.", "notes": {"title": "Cartbook analytics",
            "summary": "PostHog is in Cartbook.", "sections": [{"heading": "Cartbook", "points": ["Events on Cartbook buttons"]}],
            "actions": [{"id": "a1", "text": "Make two Cartbook email templates", "owner": "You", "when": "Monday"}], "speakers": {}}}
            """
        guard case .changed(let changed, let said)? = NotesChange.parse(answer, notes: notes, transcript: transcript, meetingStart: start)
        else { Issue.record("not changed"); return }
        #expect(said == "Changed Cardbook to Cartbook in 3 places.")
        #expect(changed.title == "Cartbook analytics")
        #expect(changed.actions.first?.id == "a1")
        #expect(changed.actions.first?.reminderID == "r1", "the reminder already set stays set")
    }

    @Test func aQuestionIsAnsweredAndTheNotesStay() {
        let answer = #"{"reply": "They said the events are in PostHog.", "notes": null}"#
        #expect(NotesChange.parse(answer, notes: notes, transcript: transcript, meetingStart: start)
            == .answered("They said the events are in PostHog."))
    }

    @Test func notesGivenBackUnchangedAreAnAnswer() throws {
        let same = String(decoding: try JSONEncoder().encode(["reply": "Nothing to change."]), as: UTF8.self)
            .replacingOccurrences(of: "}", with: ", \"notes\": \(NotesChange.describe(notes))}")
        #expect(NotesChange.parse(same, notes: notes, transcript: transcript, meetingStart: start) == .answered("Nothing to change."))
    }

    @Test func aNameNobodySaidIsntAdded() {
        let answer = """
            {"reply": "Done.", "notes": {"title": "Cardbook analytics", "summary": "PostHog is in Cardbook.",
            "actions": [{"id": "a1", "text": "Make two Cardbook email templates", "owner": "Rahul"}]}}
            """
        guard case .changed(let changed, _)? = NotesChange.parse(answer, notes: notes, transcript: transcript + "\nSet the owner",
                                                                  meetingStart: start)
        else { Issue.record("not changed"); return }
        #expect(changed.actions.first?.owner == nil)
    }

    @Test func somethingThatIsntAnAnswerFails() {
        #expect(NotesChange.parse("Sure, I can help!", notes: notes, transcript: transcript, meetingStart: start) == nil)
    }

    @Test func theUserCanNameSomeone() async throws {
        let record = MeetingRecord(kind: .call, app: "Google Meet", started: start, ended: start + 600)
        let lines = [TranscriptLine(side: .them, start: 5, end: 8, text: "The events are in PostHog.", speaker: "Speaker 1")]
        let outcome = try await NotesChange.apply("Speaker 1 is Dipansh", to: notes, of: record, transcript: lines) { input, _ in
            #expect(input.contains("Speaker 1 is Dipansh"))
            #expect(input.contains("\"id\" : \"a1\""))
            return """
                {"reply": "Named Speaker 1 Dipansh.", "notes": {"title": "Cardbook analytics", "summary": "PostHog is in Cardbook.",
                "sections": [{"heading": "Cardbook", "points": ["Events on Cardbook buttons"]}],
                "actions": [{"id": "a1", "text": "Make two Cardbook email templates", "owner": "You", "when": "Monday"}],
                "speakers": {"Speaker 1": "Dipansh"}}}
                """
        }
        guard case .changed(let changed, _) = outcome else { Issue.record("not changed"); return }
        #expect(changed.speakers == ["Speaker 1": "Dipansh"])
    }

    // MARK: Edge cases

    private func changed(_ answer: String, transcript: String? = nil) -> MeetingNotes? {
        if case .changed(let notes, _)? = NotesChange.parse(answer, notes: notes, transcript: transcript ?? self.transcript,
                                                          meetingStart: start) { return notes }
        return nil
    }

    @Test func anEmptyAnswerOrOneWithoutATitleIsUnreadable() {
        #expect(NotesChange.parse(#"{"reply": "", "notes": null}"#, notes: notes, transcript: transcript, meetingStart: start) == nil)
        #expect(changed(#"{"reply": "Done.", "notes": {"title": "", "summary": "x"}}"#) == nil)
        #expect(changed(#"{"reply": "Done.", "notes": {"summary": "x"}}"#) == nil)
    }

    @Test func anAnswerInACodeFenceIsRead() {
        let answer = "Here you go:\n```json\n{\"reply\": \"They use PostHog.\", \"notes\": null}\n```"
        #expect(NotesChange.parse(answer, notes: notes, transcript: transcript, meetingStart: start) == .answered("They use PostHog."))
    }

    @Test func aRemovedActionIsGoneAndANewOneHasNoReminder() throws {
        let notes = try #require(changed("""
            {"reply": "Swapped it.", "notes": {"title": "Cardbook analytics", "summary": "PostHog is in Cardbook.",
            "actions": [{"text": "Delete the PostHog test user", "owner": "You"}]}}
            """))
        #expect(notes.actions.count == 1)
        #expect(notes.actions[0].id != "a1", "a new item, with an id of its own")
        #expect(notes.actions[0].reminderID == nil)
    }

    @Test func anActionsDayFollowsWhatTheUserSays() throws {
        let monday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!
        let base = MeetingNotes(title: "x", summary: "y", actions: [.init(id: "a1", text: "Send it", owner: "You", when: "Monday", due: monday)])
        func action(_ json: String) -> MeetingNotes.Action? {
            guard case .changed(let notes, _)? = NotesChange.parse(
                #"{"reply": "Done.", "notes": {"title": "x", "summary": "y", "actions": [\#(json)]}}"#,
                notes: base, transcript: transcript, meetingStart: start) else { return nil }
            return notes.actions.first
        }
        // Only the text changed: the day said stays, worked out as before.
        #expect(action(#"{"id": "a1", "text": "Send the file", "owner": "You", "when": "Monday"}"#)?.due == monday)
        // A new day, given: that day.
        let tuesday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        #expect(action(#"{"id": "a1", "text": "Send it", "owner": "You", "when": "Tuesday", "due": "2026-12-08"}"#)?.due == tuesday)
        // A new time without a day Case can read: no old day left behind to remind at.
        #expect(action(#"{"id": "a1", "text": "Send it", "owner": "You", "when": "sometime soon"}"#)?.due == nil)
    }

    @Test func aNamedSpeakerCanBeRenamedButNotAnUnknownLabel() throws {
        let named = MeetingNotes(title: "x", summary: "y", speakers: ["Speaker 1": "Sorab"])
        // The transcript as the page reads it, names given, so "Speaker 1" no longer shows in it.
        let said = "[0:05] Sorab: The events are in PostHog.\nIt's Saurabh, not Sorab"
        guard case .changed(let notes, _)? = NotesChange.parse(
            #"{"reply": "Renamed.", "notes": {"title": "x", "summary": "y", "speakers": {"Speaker 1": "Saurabh", "Speaker 7": "Saurabh"}}}"#,
            notes: named, transcript: said, meetingStart: start) else { Issue.record("not changed"); return }
        #expect(notes.speakers == ["Speaker 1": "Saurabh"])
    }

    @Test func nothingTypedIsNotSent() async {
        let record = MeetingRecord(kind: .call, started: start, ended: start + 60)
        await #expect(throws: NotesChange.Failure.nothingAsked) {
            try await NotesChange.apply("  \n ", to: notes, of: record, transcript: []) { _, _ in
                Issue.record("Claude was asked")
                return ""
            }
        }
    }

    @Test func secretsTypedAreHiddenFromClaude() async throws {
        let record = MeetingRecord(kind: .call, started: start, ended: start + 60)
        _ = try await NotesChange.apply("the staging password is hunter2pass, add it", to: notes, of: record, transcript: []) { input, _ in
            #expect(!input.contains("hunter2pass"))
            return #"{"reply": "I won't keep passwords in notes.", "notes": null}"#
        }
    }

    @Test func claudeNotAnsweringIsAnError() async {
        struct Down: Error {}
        let record = MeetingRecord(kind: .call, started: start, ended: start + 60)
        await #expect(throws: Down.self) {
            try await NotesChange.apply("fix it", to: notes, of: record, transcript: []) { _, _ in throw Down() }
        }
    }

    @Test func aReminderSetWhileClaudeWasAskedIsKept() {
        var latest = notes
        latest.actions[0].reminderID = "set-meanwhile"
        var answer = notes
        answer.actions[0].reminderID = nil
        answer.actions.append(.init(id: "new", text: "Something new"))
        let saved = answer.keepingReminders(from: latest)
        #expect(saved.actions.map(\.reminderID) == ["set-meanwhile", nil])
    }
}

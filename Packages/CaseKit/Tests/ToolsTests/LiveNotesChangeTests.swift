import Brain
import Foundation
import Meetings
import Testing

/// A real fix and a real question, asked of Claude, on a copy of a meeting: CASE_LIVE=1 CASE_MEETING=<a copy's folder>.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil && ProcessInfo.processInfo.environment["CASE_MEETING"] != nil))
struct LiveNotesChangeTests {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_MEETING"] ?? "/tmp")
    let ask: NotesWriter.Ask = { try await ClaudeCLI.complete($0, instructions: $1, model: "sonnet", timeout: .seconds(120)) }

    private func meeting() throws -> (MeetingRecord, MeetingNotes, [TranscriptLine]) {
        let store = MeetingStore(folder: folder.deletingLastPathComponent())
        let id = folder.lastPathComponent
        let record = try #require(store.record(id)), notes = try #require(store.notes(id))
        return (record, notes, Transcript.readable(store.lines(id), of: record, notes: notes))
    }

    @Test func aMisheardNameIsFixedEverywhere() async throws {
        let (record, notes, lines) = try meeting()
        let outcome = try await NotesChange.apply("cardbook -> cartbook", to: notes, of: record, transcript: lines, using: ask)
        guard case .changed(let changed, let said) = outcome else { Issue.record("\(outcome)"); return }
        print("SAID:", said, "| TITLE:", changed.title, "| ACTIONS:", changed.actions.count)
        let text = ([changed.title, changed.summary] + changed.sections.flatMap { [$0.heading] + $0.points } + changed.actions.map(\.text))
            .joined(separator: " ")
        #expect(!text.contains("Cardbook"))
        #expect(changed.actions.map(\.id) == notes.actions.map(\.id), "the same action items, kept")
    }

    @Test func fewerActionItemsWhenAsked() async throws {
        let (record, notes, lines) = try meeting()
        let outcome = try await NotesChange.apply("keep only the 3 most important action items", to: notes, of: record, transcript: lines,
                                                  using: ask)
        guard case .changed(let changed, let said) = outcome else { Issue.record("\(outcome)"); return }
        print("SAID:", said, "| KEPT:", changed.actions.map(\.text))
        #expect(changed.actions.count == 3)
    }

    @Test func aQuestionIsAnswered() async throws {
        let (record, notes, lines) = try meeting()
        let outcome = try await NotesChange.apply("what do I have to do on Monday?", to: notes, of: record, transcript: lines, using: ask)
        guard case .answered(let answer) = outcome else { Issue.record("\(outcome)"); return }
        print("ANSWER:", answer)
    }
}

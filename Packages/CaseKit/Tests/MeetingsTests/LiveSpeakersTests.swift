import Foundation
@testable import Meetings
import Testing

/// Three of the Mac's voices taking turns, in nine sound files on the meeting's clock, the way a call's side is
/// kept. Runs only with CASE_LIVE set: the first run downloads the speaker models. The files are made with `say`
/// into CASE_VOICES: Daniel, Samantha and Aman taking turns. Two voices as alike as Samantha and Karen are heard as one.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil && ProcessInfo.processInfo.environment["CASE_VOICES"] != nil))
struct LiveSpeakersTests {
    @Test func threeVoicesAreToldApart() async throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_VOICES"]!)
        let segments = try await Speakers().find(in: folder, side: .them)
        let speakers = Set(segments.map(\.speaker))
        print("Speakers found:", speakers.sorted(), segments.map { "\($0.speaker) \(Int($0.start))–\(Int($0.end))" })
        #expect(speakers.count == 3)

        // A line for each turn, where each file starts: the turns go Daniel, Samantha, Karen, three times.
        let starts = try FileManager.default.contentsOfDirectory(atPath: folder.path).compactMap { Speakers.start(of: $0, side: .them) }.sorted()
        let lines = starts.enumerated().map { index, start in
            TranscriptLine(side: .them, start: start, end: (index + 1 < starts.count ? starts[index + 1] : start + 4) - 0.7, text: "Turn \(index + 1)")
        }
        let labelled = Speakers.label(lines, side: .them, segments: segments).map(\.speaker)
        print("Labelled:", labelled)
        #expect(labelled == ["Speaker 1", "Speaker 2", "Speaker 3", "Speaker 1", "Speaker 2", "Speaker 3", "Speaker 1", "Speaker 2", "Speaker 3"])
    }
}

/// A meeting Case really recorded, with nobody speaking on the user's side: CASE_MEETING=<the meeting's folder>.
/// Everything the mic heard was the call through the speakers, so none of it should be left as the user's.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_MEETING"] != nil))
struct LiveEchoTests {
    @Test func theMicsEchoIsAllDropped() throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_MEETING"]!)
        let store = MeetingStore(folder: folder.deletingLastPathComponent())
        let id = folder.lastPathComponent
        let record = try #require(store.record(id))
        let kept = Transcript.cleaned(store.lines(id), asides: record.asides).filter { $0.side == .you }
        #expect(kept.isEmpty, "\(kept.map(\.text))")
    }
}

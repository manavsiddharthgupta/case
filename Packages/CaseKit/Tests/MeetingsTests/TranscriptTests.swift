import Foundation
@testable import Meetings
import Testing

/// The transcript made readable, and meetings kept on disk.
struct TranscriptTests {
    private func line(_ side: TranscriptLine.Side, _ start: Double, _ text: String, end: Double? = nil) -> TranscriptLine {
        TranscriptLine(side: side, start: start, end: end ?? start + 3, text: text)
    }

    @Test func theMicHearingTheCallIsDropped() {
        let lines = [
            line(.them, 10, "Can you send the login API doc by Friday?"),
            line(.you, 11, "can you send the login API doc by friday"),
            line(.you, 15, "Yes, I'll send it tomorrow morning."),
        ]
        #expect(Transcript.cleaned(lines).map(\.text) == ["Can you send the login API doc by Friday?", "Yes, I'll send it tomorrow morning."])
    }

    @Test func anEchoMisheardByALetterIsStillAnEcho() {
        let lines = [line(.them, 20, "Hi, Sorab."), line(.you, 20.4, "Hi, Sorad.")]
        #expect(Transcript.cleaned(lines).map(\.text) == ["Hi, Sorab."])
        #expect(Transcript.alike("cart", "card"), "a letter off")
        #expect(!Transcript.alike("yes", "yet"), "too short to tell")
        #expect(!Transcript.alike("migration", "integration"))
    }

    @Test func theSameWordsMuchLaterArentAnEcho() {
        let lines = [line(.them, 10, "Let's ship the auth layer this week"), line(.you, 120, "Let's ship the auth layer this week")]
        #expect(Transcript.cleaned(lines).count == 2, "the user repeating it later said it")
    }

    @Test func aShortReplyIsntTakenForAnEcho() {
        let lines = [line(.them, 10, "Yeah, sounds good to me"), line(.you, 11, "Yeah")]
        #expect(Transcript.cleaned(lines).count == 2)
        let both = [line(.them, 10, "Yeah"), line(.you, 10.5, "yeah")]
        #expect(Transcript.cleaned(both).count == 1, "but the very same word at the same time is")
    }

    @Test func whatTheUserSaidToCaseIsDropped() {
        let lines = [line(.you, 30, "Remind me to call Rahul at six"), line(.them, 31, "Okay, moving on"), line(.room, 32, "what's next")]
        let cleaned = Transcript.cleaned(lines, asides: [29 ... 34])
        #expect(cleaned.map(\.text) == ["Okay, moving on"], "the call's side was the call, not the user")
    }

    @Test func inOrderAndWithoutEmptyLines() {
        let lines = [line(.them, 20, "Second"), line(.you, 5, "First"), line(.them, 30, "  ")]
        #expect(Transcript.cleaned(lines).map(\.text) == ["First", "Second"])
    }

    @Test func readableText() {
        var named = line(.them, 3725, "Shipping Friday")
        named.speaker = "Saurabh"
        #expect(Transcript.text([line(.you, 65, "Hi all"), named, line(.room, 4, "Morning")])
            == "[1:05] You: Hi all\n[1:02:05] Saurabh: Shipping Friday\n[0:04] Someone: Morning")
    }
}

struct MeetingStoreTests {
    private func store() -> MeetingStore {
        MeetingStore(folder: FileManager.default.temporaryDirectory.appending(path: "meetings-\(UUID().uuidString)"))
    }

    @Test func keepsTheMeetingAndEachLine() throws {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let record = MeetingRecord(kind: .call, app: "Zoom", started: Date(timeIntervalSince1970: 1_000_000))
        try store.create(record)
        try store.append(TranscriptLine(side: .you, start: 1, end: 2, text: "Hello"), to: record.id)
        try store.append(TranscriptLine(side: .them, start: 2, end: 4, text: "Hi there"), to: record.id)
        #expect(store.record(record.id) == record)
        #expect(store.lines(record.id).map(\.text) == ["Hello", "Hi there"])
        #expect(store.unfinished().map(\.id) == [record.id])
    }

    @Test func aLineCutOffByACrashIsSkipped() throws {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let record = MeetingRecord(kind: .room, started: .now)
        try store.create(record)
        try store.append(TranscriptLine(side: .room, start: 1, end: 2, text: "Kept"), to: record.id)
        let url = store.folder.appending(path: record.id).appending(path: "lines.jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"side":"room","start":3,"te"#.utf8))
        try handle.close()
        #expect(store.lines(record.id).map(\.text) == ["Kept"])
    }

    @Test func audioStaysUntilSpeakersAreFound() throws {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        var record = MeetingRecord(kind: .call, started: .now, ended: .now)
        try store.create(record)
        let audio = store.audioFolder(record.id).appending(path: "them-0.caf")
        try Data([1, 2, 3]).write(to: audio)
        store.deleteLeftoverAudio()
        #expect(FileManager.default.fileExists(atPath: audio.path), "speakers aren't found yet")
        record.speakersFound = true
        try store.save(record)
        store.deleteLeftoverAudio()
        #expect(!FileManager.default.fileExists(atPath: audio.path))
        #expect(store.record(record.id) != nil, "the meeting itself stays")
    }

    @Test func aMeetingCutOffByACrashIsClosedAtItsLastLine() throws {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let started = Date(timeIntervalSince1970: 1_000_000)
        let record = MeetingRecord(kind: .call, app: "Zoom", started: started)
        try store.create(record)
        try store.append(TranscriptLine(side: .them, start: 100, end: 640, text: "Last thing said"), to: record.id)
        let finished = store.finishInterrupted()
        #expect(finished.map(\.ended) == [started + 640])
        #expect(store.unfinished().isEmpty)
        #expect(store.finishInterrupted().isEmpty, "only once")
    }
}

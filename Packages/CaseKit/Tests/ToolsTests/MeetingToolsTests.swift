import Brain
import Foundation
import Meetings
@testable import Tools
import Testing

/// Finding meetings and reading one, as Claude does when asked about a call.
struct MeetingToolsTests {
    private let store = MeetingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func tools() -> [String: Tool] {
        Dictionary(uniqueKeysWithValues: MeetingTools.all(store).map { ($0.name, $0) })
    }

    private func meeting(_ title: String, daysAgo: Double, line: String, speaker: String? = nil) throws -> MeetingRecord {
        let started = Date.now.addingTimeInterval(-daysAgo * 86400)
        let record = MeetingRecord(kind: .call, app: "Zoom", started: started, ended: started.addingTimeInterval(600))
        try store.create(record)
        try store.append(TranscriptLine(side: .them, start: 4, end: 8, text: line, speaker: speaker), to: record.id)
        try store.append(TranscriptLine(side: .you, start: 10, end: 12, text: "Sounds good."), to: record.id)
        try store.saveNotes(MeetingNotes(title: title, summary: "\(title) summary.", actions: [.init(text: "Send the deck", owner: "You", when: "by Friday")],
                                         speakers: speaker.map { [$0: "Priya"] } ?? [:]), of: record.id)
        return record
    }

    @Test func meetingsAreFoundByWordsAndRead() async throws {
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let sync = try meeting("Login API sync", daysAgo: 0, line: "The keys come Friday.", speaker: "Speaker 1")
        _ = try meeting("Hampi trip", daysAgo: 2, line: "Book the train.")

        let all = await tools()["find_meetings"]!.run([:])
        #expect(all.text.contains("Login API sync") && all.text.contains("Hampi trip"))
        #expect(all.text.range(of: "Login API sync")!.lowerBound < all.text.range(of: "Hampi trip")!.lowerBound, "newest first")

        let found = await tools()["find_meetings"]!.run(["words": "keys friday"])
        #expect(found.text.contains("Login API sync") && !found.text.contains("Hampi"), "words in the transcript count too")
        #expect(found.text.contains("To do: Send the deck (You), by Friday"))

        let read = await tools()["read_meeting"]!.run(["id": .string(sync.id)])
        #expect(read.text.contains("Priya: The keys come Friday."), "speakers by the names the notes found")
        #expect(read.text.contains("You: Sounds good."))
        #expect(await tools()["read_meeting"]!.run(["id": "nope"]).isError)
    }
}

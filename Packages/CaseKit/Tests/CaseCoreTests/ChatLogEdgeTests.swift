@testable import CaseCore
import Foundation
import Testing

/// The chat history's edges: months, missing and broken files, chats picked up again, odd text.
struct ChatLogEdgeTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "activity-edge-\(UUID().uuidString)")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    private var files: [URL] { ActivityLog.files(in: folder, legacy: []) }

    private func write(_ entries: [[String: JSON]]) {
        for entry in entries { ActivityLog.append(entry, to: folder, calendar: calendar) }
    }

    private func turn(_ chat: String, _ turn: String) -> ActivityLog.Turn { ActivityLog.Turn(chat: chat, turn: turn) }

    private func asked(_ question: String, _ time: String, _ id: ActivityLog.Turn) -> [String: JSON] {
        ActivityLog.entry("asked", ["question": .string(question), "source": "window, typed"], turn: id, at: at(time))
    }

    private func ended(_ event: String, _ answer: String, _ time: String, _ id: ActivityLog.Turn, error: String? = nil) -> [String: JSON] {
        var details: [String: JSON] = ["answer": .string(answer), "steps": []]
        if let error { details["error"] = .string(error) }
        return ActivityLog.entry(event, details, turn: id, at: at(time))
    }

    private func lines(_ file: URL) throws -> [String] {
        String(decoding: try Data(contentsOf: file), as: UTF8.self).split(separator: "\n").map(String.init)
    }

    @Test func noLogYetIsNoChats() {
        #expect(files.isEmpty)
        #expect(ChatLog.load(files: files).isEmpty)
    }

    @Test func theMonthIsTheMacsNotUTCs() {
        // 20:00 UTC on 30 November is 1 December in India.
        let file = ActivityLog.monthFile(for: at("2026-11-30T20:00:00Z"), in: folder, calendar: calendar)
        #expect(file.lastPathComponent == "2026-12.jsonl")
    }

    @Test func aChatAcrossTwoMonthsIsOneChatAndDeletesFromBoth() throws {
        let a = turn("c1", "t1"), b = turn("c1", "t2"), other = turn("c2", "t3")
        write([asked("Plan Hampi", "2026-11-30T23:50:00+05:30", a), ended("answered", "Sure.", "2026-11-30T23:51:00+05:30", a),
               asked("And Badami?", "2026-12-01T00:05:00+05:30", b), ended("answered", "Also.", "2026-12-01T00:06:00+05:30", b),
               asked("Something else", "2026-12-01T09:00:00+05:30", other)])
        #expect(files.count == 2)
        let chats = ChatLog.load(files: files)
        #expect(chats.first { $0.id == "c1" }?.turns.map(\.question) == ["Plan Hampi", "And Badami?"])

        try ChatLog.delete(try #require(chats.first { $0.id == "c1" }), files: files)
        let left = ChatLog.load(files: files)
        #expect(left.map(\.id) == ["c2"])
        #expect(try lines(files[0]).isEmpty, "November had only the deleted chat")
    }

    @Test func aChatPickedUpDaysLaterStaysOneChatAndMovesToTheTop() {
        let first = turn("c1", "t1"), later = turn("c1", "t9"), middle = turn("c2", "t2")
        write([asked("Old question", "2026-11-20T10:00:00+05:30", first), ended("answered", "Old answer", "2026-11-20T10:01:00+05:30", first),
               asked("Another chat", "2026-11-25T10:00:00+05:30", middle), ended("answered", "Hi", "2026-11-25T10:01:00+05:30", middle),
               asked("Follow-up", "2026-12-03T10:00:00+05:30", later), ended("answered", "New answer", "2026-12-03T10:01:00+05:30", later)])
        let chats = ChatLog.load(files: files)
        #expect(chats.map(\.id) == ["c1", "c2"])
        #expect(chats[0].turns.map(\.question) == ["Old question", "Follow-up"])
        #expect(chats[0].title == "Old question")
    }

    @Test func twoChatsInterleavedKeepTheirOwnAnswers() {
        let a = turn("A", "a1"), b = turn("B", "b1")
        write([asked("Question A", "2026-12-03T10:00:00Z", a), asked("Question B", "2026-12-03T10:00:05Z", b),
               ActivityLog.entry("tool", ["name": "search_notes", "input": [:], "reply": "for B", "failed": false], turn: b, at: at("2026-12-03T10:00:06Z")),
               ended("answered", "Answer A", "2026-12-03T10:00:10Z", a), ended("answered", "Answer B", "2026-12-03T10:00:20Z", b)])
        let chats = ChatLog.load(files: files)
        #expect(chats.first { $0.id == "A" }?.turns.first?.answer == "Answer A")
        #expect(chats.first { $0.id == "A" }?.turns.first?.tools.isEmpty == true)
        #expect(chats.first { $0.id == "B" }?.turns.first?.tools.map(\.reply) == ["for B"])
    }

    @Test func anAnswerWithoutItsQuestionIsLeftOut() {
        write([ended("answered", "Orphan", "2026-12-03T10:00:00Z", turn("ghost", "g1"))])
        #expect(ChatLog.load(files: files).isEmpty)
    }

    @Test func anEntryWithAnUnreadableTimeIsSkipped() {
        var broken = asked("When?", "2026-12-03T10:00:00Z", turn("c", "t"))
        broken["at"] = "yesterday-ish"
        write([broken])
        #expect(ChatLog.load(files: files).isEmpty)
    }

    @Test func howAChatEndedIsntAChatOfItsOwn() {
        write([ActivityLog.entry("chat ended", ["reason": "esc"], turn: turn("c", ""), at: at("2026-12-03T10:00:00Z"))])
        #expect(ChatLog.load(files: files).isEmpty)
    }

    @Test func anAnswerCutShortKeepsWhatWasWritten() throws {
        let id = turn("c", "t")
        write([asked("Write a long essay", "2026-12-03T10:00:00Z", id), ended("stopped", "The first paragraph", "2026-12-03T10:00:09Z", id)])
        let saved = try #require(ChatLog.load(files: files).first?.turns.first)
        #expect(saved.status == .stopped)
        #expect(saved.answer == "The first paragraph")
        #expect(saved.ended == at("2026-12-03T10:00:09Z"))
    }

    @Test func emojiNewlinesAndQuotesComeBackExactly() throws {
        let question = "Kya scene hai? 🙂\n\"Quoted\" and \\ back-slashed\tand tabbed — हिंदी"
        let id = turn("c", "t")
        write([asked(question, "2026-12-03T10:00:00Z", id)])
        #expect(try #require(ChatLog.load(files: files).first).turns.first?.question == question)
    }

    @Test func deletingAChatKeepsEverythingElseInTheFileExactly() throws {
        let id = turn("c", "t")
        write([ActivityLog.entry("downloads paused", [:], turn: nil, at: at("2026-12-03T09:00:00Z")),
               asked("Delete me", "2026-12-03T10:00:00Z", id), ended("answered", "Ok", "2026-12-03T10:00:05Z", id),
               ActivityLog.entry("chat ended", ["reason": "esc"], turn: turn("c", ""), at: at("2026-12-03T10:01:00Z"))])
        let file = try #require(files.first)
        var data = try Data(contentsOf: file)
        data.append(Data("not json at all\n".utf8))
        try data.write(to: file)
        let before = try lines(file)

        try ChatLog.delete(try #require(ChatLog.load(files: files).first), files: files)
        #expect(try lines(file) == [before[0], "not json at all"], "only the chat's three lines go, the rest stay as they were")
    }

    @Test func deletingAChatThatsAlreadyGoneChangesNothing() throws {
        let id = turn("c", "t")
        write([asked("Keep me", "2026-12-03T10:00:00Z", id)])
        let file = try #require(files.first)
        let before = try Data(contentsOf: file)
        try ChatLog.delete(ChatLog.Chat(id: "nope", turns: [.init(id: "nope-t", question: "x", asked: .now)]), files: files)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func aTurnWithNoAnswerTellsClaudeSo() throws {
        let chat = ChatLog.Chat(id: "c", turns: [.init(id: "t", question: "Are you there?", asked: .now)])
        #expect(try #require(ChatLog.context(of: chat)).contains("User: Are you there?\nYou: (no answer)"))
    }

    @Test func aChatWithNothingInItHasNoContext() {
        #expect(ChatLog.context(of: ChatLog.Chat(id: "c", turns: [])) == nil)
    }

    @Test func oneTurnLongerThanTheLimitIsCutToIt() throws {
        let huge = String(repeating: "a", count: 50_000)
        let chat = ChatLog.Chat(id: "c", turns: [.init(id: "t", question: "Q", asked: .now, answer: huge, status: .done)])
        let context = try #require(ChatLog.context(of: chat, limit: 1_000))
        #expect(context.count < 1_300)
    }

    @Test(arguments: [
        ("", ""),
        ("   \n\t  ", ""),
        ("Where's\n\nmy   PAN?", "Where's my PAN?"),
        (String(repeating: "a", count: 48), String(repeating: "a", count: 48)),
        (String(repeating: "a", count: 60), String(repeating: "a", count: 48) + "…"),
        ("Tell me about the temples of Hampi, Badami, and Aihole, please", "Tell me about the temples of Hampi, Badami, and…"),
    ])
    func titles(question: String, title: String) {
        #expect(ChatLog.title(question) == title)
    }

    @Test func aTitleIsNeverLongerThanTheRowAllows() {
        for count in [47, 48, 49, 50, 100] {
            let question = (0..<count).map { _ in "word" }.joined(separator: " ")
            #expect(ChatLog.title(question).count <= 49)
        }
    }
}

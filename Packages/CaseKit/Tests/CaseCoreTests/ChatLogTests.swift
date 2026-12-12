@testable import CaseCore
import Foundation
import Testing

struct ChatLogTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "activity-\(UUID().uuidString)")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    private func write(_ entries: [[String: JSON]]) {
        for entry in entries { ActivityLog.append(entry, to: folder, calendar: calendar) }
    }

    private func asked(_ question: String, _ time: String, _ turn: ActivityLog.Turn? = nil, source: String? = "notch, typed") -> [String: JSON] {
        var details: [String: JSON] = ["question": .string(question)]
        if let source { details["source"] = .string(source) }
        return ActivityLog.entry("asked", details, turn: turn, at: at(time))
    }

    private func answered(_ answer: String, _ time: String, _ turn: ActivityLog.Turn? = nil, event: String = "answered") -> [String: JSON] {
        ActivityLog.entry(event, ["answer": .string(answer), "steps": ["Searching your notes"]], turn: turn, at: at(time))
    }

    private func tool(_ name: String, _ time: String, _ turn: ActivityLog.Turn? = nil) -> [String: JSON] {
        ActivityLog.entry("tool", ["name": .string(name), "input": ["query": "PMS"], "reply": "Found 2 notes", "failed": false], turn: turn, at: at(time))
    }

    private var files: [URL] { ActivityLog.files(in: folder, legacy: []) }

    @Test func eachMonthHasItsOwnFile() throws {
        write([asked("Old one", "2026-11-30T10:00:00Z"), asked("New one", "2026-12-01T10:00:00Z")])
        #expect(files.map(\.lastPathComponent) == ["2026-11.jsonl", "2026-12.jsonl"])
    }

    @Test func aChatIsItsQuestionsWithTheirToolsAndAnswers() throws {
        let first = ActivityLog.Turn(chat: "c1", turn: "t1"), second = ActivityLog.Turn(chat: "c1", turn: "t2")
        write([
            asked("Did I delete the PMS note?", "2026-12-02T09:00:00Z", first),
            tool("search_notes", "2026-12-02T09:00:05Z", first),
            answered("Yes, it's only in Notion now.", "2026-12-02T09:00:09Z", first),
            asked("When?", "2026-12-02T09:01:00Z", second, source: "window, spoken"),
            answered("Yesterday at 6 pm.", "2026-12-02T09:01:04Z", second, event: "stopped"),
        ])
        let chats = ChatLog.fromDiary(files: files)
        #expect(chats.count == 1)
        let chat = try #require(chats.first)
        #expect(chat.title == "Did I delete the PMS note?")
        #expect(chat.turns.map(\.question) == ["Did I delete the PMS note?", "When?"])
        #expect(chat.turns[0].steps.map(\.name) == ["search_notes"])
        #expect(chat.turns[0].status == .done)
        #expect(chat.turns[0].steps.map(\.label) == ["Searching your notes"], "the tools come before the words they led to")
        #expect(chat.turns[0].parts.count == 2 && chat.turns[0].answer == "Yes, it's only in Notion now.")
        #expect(chat.turns[1].status == .stopped)
        #expect(chat.turns[1].source == "window, spoken")
        #expect(chat.updated == at("2026-12-02T09:01:04Z"))
    }

    @Test func theChatUsedLastComesFirst() throws {
        write([
            asked("Older", "2026-12-02T09:00:00Z", .init(chat: "a", turn: "1")),
            asked("Newer", "2026-12-02T10:00:00Z", .init(chat: "b", turn: "2")),
            asked("Back to the older one", "2026-12-02T11:00:00Z", .init(chat: "a", turn: "3")),
        ])
        #expect(ChatLog.fromDiary(files: files).map(\.id) == ["a", "b"])
    }

    @Test func entriesFromBeforeChatIDsGroupByQuietGaps() throws {
        write([
            asked("Weather in Delhi?", "2026-12-01T09:00:00Z", source: nil),
            tool("WebSearch", "2026-12-01T09:00:03Z"),
            answered("24°C and clear.", "2026-12-01T09:00:08Z"),
            asked("And tomorrow?", "2026-12-01T09:05:00Z", source: nil),
            answered("Rain likely.", "2026-12-01T09:05:06Z"),
            asked("Open my resume", "2026-12-01T09:40:00Z", source: nil),
            answered("Opened it.", "2026-12-01T09:40:05Z"),
        ])
        let chats = ChatLog.fromDiary(files: files)
        #expect(chats.map { $0.turns.map(\.question) } == [["Open my resume"], ["Weather in Delhi?", "And tomorrow?"]])
        #expect(chats.last?.turns.first?.steps.map(\.name) == ["WebSearch"])
        #expect(chats.last?.turns.last?.answer == "Rain likely.")
    }

    @Test func aToolCallOutsideAChatLongAfterAnOldOneLeavesItAlone() throws {
        write([asked("Where's the PAN card?", "2026-11-20T10:00:00Z", source: nil), answered("In Downloads.", "2026-11-20T10:00:20Z"),
               tool("search_notes", "2026-11-21T23:00:00Z"), answered("Summed up the day.", "2026-11-21T23:00:30Z")])
        let chats = ChatLog.fromDiary(files: files)
        #expect(chats.count == 1)
        #expect(chats[0].turns[0].answer == "In Downloads.")
        #expect(chats[0].turns[0].steps.isEmpty)
    }

    @Test func entriesWithoutIDsAfterNewChatsDontJoinAnOldOne() throws {
        let turn = ActivityLog.Turn(chat: "c1", turn: "t1")
        write([asked("Old question", "2026-11-20T10:00:00Z", source: nil), asked("New question", "2026-11-20T10:01:00Z", turn),
               tool("search_notes", "2026-11-20T10:02:00Z")])
        let chats = ChatLog.fromDiary(files: files)
        #expect(chats.flatMap(\.turns).allSatisfy { $0.steps.isEmpty })
    }

    @Test func eventsThatArentPartOfAChatAreLeftOut() throws {
        write([
            ActivityLog.entry("file saved", ["label": "Bill"], turn: nil, at: at("2026-12-01T08:00:00Z")),
            asked("Hi", "2026-12-01T09:00:00Z", .init(chat: "c", turn: "t")),
            ActivityLog.entry("reminder", ["id": "r1"], turn: nil, at: at("2026-12-01T09:00:01Z")),
        ])
        let chats = ChatLog.fromDiary(files: files)
        #expect(chats.count == 1)
        #expect(chats.first?.turns.count == 1)
    }

    @Test func aQuestionWithNoAnswerIsUnfinished() throws {
        write([asked("Hi", "2026-12-01T09:00:00Z", .init(chat: "c", turn: "t"))])
        #expect(ChatLog.fromDiary(files: files).first?.turns.first?.status == .unfinished)
    }

    @Test func aFailedAnswerKeepsItsError() throws {
        let turn = ActivityLog.Turn(chat: "c", turn: "t")
        write([asked("Hi", "2026-12-01T09:00:00Z", turn),
               ActivityLog.entry("failed", ["answer": "", "steps": [], "error": "Claude stopped."], turn: turn, at: at("2026-12-01T09:00:02Z"))])
        #expect(ChatLog.fromDiary(files: files).first?.turns.first?.status == .failed("Claude stopped."))
    }

    @Test func deletingAChatRemovesOnlyItsLines() throws {
        let keep = ActivityLog.Turn(chat: "keep", turn: "k"), gone = ActivityLog.Turn(chat: "gone", turn: "g")
        write([
            asked("Keep me", "2026-12-02T09:00:00Z", keep),
            ActivityLog.entry("file saved", ["label": "Bill"], turn: nil, at: at("2026-12-02T09:00:01Z")),
            asked("Delete me", "2026-12-02T09:10:00Z", gone),
            tool("read_messages", "2026-12-02T09:10:02Z", gone),
            answered("Private", "2026-12-02T09:10:05Z", gone),
            answered("Kept answer", "2026-12-02T09:11:00Z", keep),
        ])
        let target = try #require(ChatLog.fromDiary(files: files).first { $0.id == "gone" })
        try ChatLog.delete(target, files: files)
        #expect(ChatLog.fromDiary(files: files).map(\.id) == ["keep"])
        let left = ActivityLog.entries(in: files).compactMap { $0["event"]?.string }
        #expect(left == ["asked", "file saved", "answered"])
    }

    private func approval(_ title: String, allowed: Bool, after: Int? = nil) -> [String: JSON] {
        var json: [String: JSON] = ["title": .string(title), "allowed": .bool(allowed)]
        if let after { json["after"] = .number(Double(after)) }
        return json
    }

    // Approvals the diary kept come over as steps, each where it was asked in the answer.
    @Test func approvalsFromTheDiarySitWhereTheyWereAsked() throws {
        let turn = ActivityLog.Turn(chat: "c", turn: "t")
        write([
            asked("order it", "2026-12-02T09:00:00Z", turn),
            ActivityLog.entry("approval", approval("Pay ₹1,499", allowed: true, after: 9), turn: turn, at: at("2026-12-02T09:00:05Z")),
            ActivityLog.entry("approval", approval("Delete", allowed: false, after: 999), turn: turn, at: at("2026-12-02T09:00:09Z")),
            answered("Checkout.Ordered.", "2026-12-02T09:00:20Z", turn),
        ])
        let kept = try #require(ChatLog.fromDiary(files: files).first?.turns.first)
        #expect(kept.parts.map { part in
            switch part {
            case .text(let text): text
            case .step(let step): "[\(step.approval?.confirmation.title ?? "") \(step.approval?.decision.rawValue ?? "")]"
            }
        } == ["Checkout.", "[Pay ₹1,499 allowed]", "Ordered.", "[Delete cancelled]"])
        #expect(kept.answer == "Checkout.Ordered.")
    }

    @Test func anApprovalThatCantBeReadIsSkipped() throws {
        let turn = ActivityLog.Turn(chat: "c", turn: "t")
        write([
            asked("order it", "2026-12-02T09:00:00Z", turn),
            ActivityLog.entry("approval", ["allowed": true], turn: turn, at: at("2026-12-02T09:00:01Z")),
            ActivityLog.entry("approval", ["title": "Pay"], turn: turn, at: at("2026-12-02T09:00:02Z")),
            ActivityLog.entry("approval", approval("Pay", allowed: false, after: -5), turn: turn, at: at("2026-12-02T09:00:03Z")),
            ActivityLog.entry("approval", approval("Pay", allowed: true), turn: ActivityLog.Turn(chat: "c", turn: "nope"),
                              at: at("2026-12-02T09:00:04Z")),
        ])
        let kept = try #require(ChatLog.fromDiary(files: files).first?.turns.first)
        #expect(kept.steps.map(\.approval) == [Step.Approval(CaseCore.Confirmation(title: "Pay"), decision: .cancelled)],
                "no title or answer, or another turn's")
    }

    @Test func deletingAChatRemovesItsApprovals() throws {
        let keep = ActivityLog.Turn(chat: "keep", turn: "k"), gone = ActivityLog.Turn(chat: "gone", turn: "g")
        write([
            asked("Keep me", "2026-12-02T09:00:00Z", keep),
            ActivityLog.entry("approval", approval("Pay", allowed: true), turn: keep, at: at("2026-12-02T09:00:01Z")),
            asked("Delete me", "2026-12-02T09:10:00Z", gone),
            ActivityLog.entry("approval", approval("Pay", allowed: true), turn: gone, at: at("2026-12-02T09:10:01Z")),
        ])
        try ChatLog.delete(try #require(ChatLog.fromDiary(files: files).first { $0.id == "gone" }), files: files)
        #expect(ActivityLog.entries(in: files).compactMap { $0["event"]?.string } == ["asked", "approval"])
        #expect(ChatLog.fromDiary(files: files).first?.turns.first?.steps.count == 1)
    }

    @Test func deletingAnOldChatWithoutIDsRemovesItsTime() throws {
        write([
            asked("First chat", "2026-12-01T09:00:00Z", source: nil),
            tool("WebSearch", "2026-12-01T09:00:02Z"),
            answered("One", "2026-12-01T09:00:05Z"),
            asked("Second chat", "2026-12-01T10:00:00Z", source: nil),
            answered("Two", "2026-12-01T10:00:05Z"),
        ])
        let first = try #require(ChatLog.fromDiary(files: files).first { $0.title == "First chat" })
        try ChatLog.delete(first, files: files)
        #expect(ChatLog.fromDiary(files: files).map(\.title) == ["Second chat"])
        #expect(ActivityLog.entries(in: files).count == 2)
    }

    @Test func continuingAChatTellsClaudeWhatWasSaid() throws {
        let chat = ChatLog.Chat(id: "c", turns: [
            .init(id: "1", question: "Tell me about Hampi.", asked: .now, answer: "It's a temple town.", status: .done),
            .init(id: "2", question: "Best time to go?", asked: .now, answer: "", status: .stopped),
        ])
        let context = try #require(ChatLog.context(of: chat))
        #expect(context.contains("User: Tell me about Hampi.\nYou: It's a temple town."))
        #expect(context.contains("User: Best time to go?\nYou: (no answer)"))
        #expect(context.firstRange(of: "Hampi.")!.lowerBound < context.firstRange(of: "Best time")!.lowerBound)
    }

    @Test func aLongChatKeepsItsNewestTurnsForClaude() throws {
        let turns = (1...50).map { ChatLog.Turn(id: "\($0)", question: "Question \($0)", asked: .now,
                                                answer: String(repeating: "word ", count: 100), status: .done) }
        let context = try #require(ChatLog.context(of: ChatLog.Chat(id: "c", turns: turns), limit: 3000))
        #expect(context.contains("Question 50"))
        #expect(!context.contains("Question 1\n"))
        #expect(context.count < 3300)
    }

    @Test func aLongFirstQuestionMakesAShortTitle() {
        #expect(ChatLog.title("So I was asking about the note from yesterday, the one about the PMS meeting, did you delete it?")
            == "So I was asking about the note from yesterday…")
        #expect(ChatLog.title("Short one") == "Short one")
        #expect(ChatLog.title("Line\nbreaks   squeezed") == "Line breaks squeezed")
    }

    @Test func linesThatCantBeReadAreSkipped() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "2026-12.jsonl")
        try Data("not json\n".utf8).write(to: file)
        write([asked("Hi", "2026-12-01T09:00:00Z", .init(chat: "c", turn: "t"))])
        #expect(ChatLog.fromDiary(files: files).count == 1)
    }

    @Test func theOldSingleFileIsReadFirst() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "activity.jsonl")
        let line = try JSON.object(asked("From the old file", "2026-11-20T09:00:00Z", source: nil)).data()
        try (line + [0x0A]).write(to: old)
        write([asked("New", "2026-12-01T09:00:00Z", .init(chat: "c", turn: "t"))])
        let all = ActivityLog.files(in: folder.appending(path: "none"), legacy: [old]) + files
        #expect(all.first == old)
        #expect(ChatLog.fromDiary(files: all).map(\.title) == ["New", "From the old file"])
    }
}

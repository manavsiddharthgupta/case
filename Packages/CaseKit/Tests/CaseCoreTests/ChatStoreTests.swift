@testable import CaseCore
import Foundation
import Testing

struct ChatStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "chats-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var store: ChatStore { ChatStore(folder: folder) }
    private let start = Date(timeIntervalSince1970: 1_765_500_000)

    private func chat(_ id: String, minutes: Double = 0, question: String = "say I'm on my way") -> ChatLog.Chat {
        let asked = start + minutes * 60
        let parts: [AnswerPart] = [
            .step(Step(id: "t1", name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to Mom",
                       input: ["to": "Mom", "text": "Bas raaste mein hoon 🙏"], state: .done, outcome: "sent to Mom")),
            .text("Done, told her."),
            .step(Step(id: "t2", name: "screen_click", app: "Chrome", label: "Clicking Pay", state: .failed,
                       approval: .init(Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout"), decision: .cancelled))),
            .text(" Okay, I didn't pay."),
        ]
        let turn = ChatLog.Turn(id: "turn-\(id)", question: question, source: "notch, spoken", asked: asked,
                                repliesTo: QuotedMessage(app: "WhatsApp", chat: "mom@s.whatsapp.net", sender: "Mom", text: "Reached? नमस्ते"),
                                parts: parts, used: [ChatLog.Used(kind: .note, title: "2 Dec", text: "Train at 6:40")], status: .done,
                                ended: asked + 9)
        return ChatLog.Chat(id: id, turns: [turn])
    }

    @Test func aChatComesBackExactlyAsItWasSaved() {
        let saved = chat("c1")
        store.save(saved)
        #expect(store.load() == [saved])
        var failed = chat("c2", minutes: 5)
        failed.turns[0].status = .failed("Claude stopped unexpectedly.")
        store.save(failed)
        #expect(store.load().first == failed, "the newest first, and a failure keeps its words")
    }

    @Test func savingAgainReplacesTheChat() {
        var chat = chat("c1")
        store.save(chat)
        chat.turns.append(ChatLog.Turn(id: "t2", question: "and Priya?", asked: start + 60, answer: "Told her too.", status: .done))
        store.save(chat)
        #expect(store.load().map(\.turns.count) == [2])
    }

    @Test func theChatUsedLastComesFirst() {
        for (id, minutes) in [("old", 0.0), ("new", 30), ("middle", 10)] { store.save(chat(id, minutes: minutes)) }
        #expect(store.load().map(\.id) == ["new", "middle", "old"])
    }

    @Test func anEmptyChatIsntSaved() {
        store.save(ChatLog.Chat(id: "empty", turns: []))
        #expect(store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "empty.json").path))
    }

    @Test func aFileThatCantBeReadIsSkippedNotLost() throws {
        store.save(chat("good"))
        try Data("{ not json".utf8).write(to: folder.appending(path: "broken.json"))
        try Data("notes".utf8).write(to: folder.appending(path: "readme.txt"))
        #expect(store.load().map(\.id) == ["good"])
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "broken.json").path), "left for someone to look at")
    }

    @Test func deletingRemovesOnlyThatChat() {
        store.save(chat("keep"))
        store.save(chat("gone", minutes: 1))
        store.delete("gone")
        store.delete("never-was")
        #expect(store.load().map(\.id) == ["keep"])
    }

    @Test func anIDCantReachOutsideTheFolder() {
        store.save(chat("../../escape", minutes: 1))
        store.save(chat("log-2026-12-01T09:00:00Z"))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        #expect(Set(names) == ["______escape.json", "log-2026-12-01T09_00_00Z.json"])
        #expect(Set(store.load().map(\.id)) == ["../../escape", "log-2026-12-01T09:00:00Z"], "the id inside is kept as it was")
    }

    @Test func chatsFromTheDiaryComeOverOnce() {
        store.save(chat("already", question: "kept as it is"))
        var asked = 0
        let diary = { () -> [ChatLog.Chat] in
            asked += 1
            return [chat("already", question: "from the diary"), chat("old", minutes: -60)]
        }
        store.bringOverFromDiary(diary)
        store.bringOverFromDiary(diary)
        #expect(asked == 1, "only the first time")
        #expect(store.load().map(\.id) == ["already", "old"])
        #expect(store.load().first?.turns.first?.question == "kept as it is", "a chat already saved isn't written over")
    }

    // Chats saved before the tools were renamed read with the new names, a helper's steps too.
    @Test func oldToolNamesReadAsTheNewOnes() {
        var old = chat("old")
        old.turns[0].parts = [.step(Step(id: "a", name: "add_note", label: "Saving a note", state: .done)),
                              .step(Step(id: "h", name: "Agent", label: "Order it", state: .done,
                                         inner: [Step(id: "b", name: "click", label: "Clicking", state: .done)])),
                              .step(Step(id: "c", name: "WebSearch", label: "Searching", state: .done))]
        store.save(old)
        let names = store.load().first?.turns.first?.steps.flatMap(\.withInner).map(\.name)
        #expect(names == ["notes_add", "Agent", "screen_click", "WebSearch"])
    }

    @Test func manyChatsLoad() {
        for index in 0..<300 { store.save(chat("chat-\(index)", minutes: Double(index))) }
        let loaded = store.load()
        #expect(loaded.count == 300 && loaded.first?.id == "chat-299" && loaded.last?.id == "chat-0")
    }
}

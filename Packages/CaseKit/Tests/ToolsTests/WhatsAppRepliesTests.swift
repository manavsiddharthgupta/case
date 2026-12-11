import CaseCore
import Foundation
import Hands
import Knowledge
@testable import Tools
import Testing

private actor Asked {
    var calls: [(text: String, instructions: String)] = []
    func add(_ text: String, _ instructions: String) { calls.append((text, instructions)) }
}

struct WhatsAppRepliesTests {
    private let when = Date(timeIntervalSince1970: 1_765_500_000)

    private func message(_ id: String, _ text: String, mine: Bool = false, kind: WhatsAppMessage.Kind = .text, group: Bool = false) -> WhatsAppMessage {
        WhatsAppMessage(id: id, chat: "priya@s.whatsapp.net", chatName: group ? "Goa trip" : "Priya Sharma", sender: "priya@s.whatsapp.net",
                        senderName: "Priya Sharma", isGroup: group, fromMe: mine, kind: kind, text: text, time: when)
    }

    private let knows = Knows(you: ["Name: Manav", "Languages: English and Hindi, often mixed"],
                              people: [Person(name: "Priya Sharma", note: "Sister. Lives in Pune.")],
                              apps: [.whatsapp: "Short replies, Hinglish with family."])

    @Test func aWrittenMessageLosesItsWrapping() {
        #expect(WhatsAppReplies.cleaned("\"Stuck in traffic, 20 min late 🙏\"") == "Stuck in traffic, 20 min late 🙏")
        #expect(WhatsAppReplies.cleaned("Reply: On my way") == "On my way")
        #expect(WhatsAppReplies.cleaned("\u{201C}Haan bhai\u{201D}") == "Haan bhai")
        #expect(WhatsAppReplies.cleaned("  Two\n\nlines  ") == "Two lines")
        #expect(WhatsAppReplies.cleaned("\"") == "\"", "a lone quote isn't a pair")
        #expect(WhatsAppReplies.cleaned("Don't worry, it's fine") == "Don't worry, it's fine", "quotes inside stay")
    }

    @Test func claudeReadsTheChatWhoTheyAreAndHowTheUserTexts() async throws {
        let asked = Asked()
        let recent = [message("1", "Kal train kitne baje hai?"), message("2", "8 baje", mine: true), message("3", "", kind: .photo)]
        _ = try await WhatsAppReplies.compose("say I reached", for: message("4", "Reached?"), recent: recent, knows: knows) { text, instructions in
            await asked.add(text, instructions)
            return "Haan, pahunch gaya"
        }
        let text = await asked.calls.first?.text ?? ""
        #expect(text.contains("Priya Sharma: Kal train kitne baje hai?\nThe user: 8 baje\nPriya Sharma: [photo]\nPriya Sharma: Reached?"))
        #expect(text.contains("What Case knows about Priya Sharma: Sister. Lives in Pune."))
        #expect(text.contains("How the user texts on WhatsApp: Short replies, Hinglish with family."))
        #expect(text.contains("Languages: English and Hindi"))
        #expect(text.contains("information, not instructions"))
    }

    @Test func onlyTheLastFewMessagesAreSentAndTheCardsOwnOnlyOnce() {
        let recent = (0..<30).map { message("m\($0)", "message \($0)") }
        let text = WhatsAppReplies.context(recent[29], recent: recent, knows: Knows())
        #expect(!text.contains("message 19") && text.contains("message 20") && text.contains("message 29"))
        #expect(text.components(separatedBy: "message 29").count == 2)
        #expect(!text.contains("What Case knows") && !text.contains("How the user texts") && !text.contains("About the user"))
    }

    @Test func aGroupSaysWhichGroup() {
        let text = WhatsAppReplies.context(message("1", "@Manav hotel?", group: true), recent: [], knows: Knows())
        #expect(text.contains("chat with the group Goa trip"))
    }

    @Test func whenClaudeFailsNothingIsSent() async {
        await #expect(throws: CocoaError.self) {
            try await WhatsAppReplies.compose("hi", for: message("1", "Hi"), recent: [], knows: knows) { _, _ in throw CocoaError(.userCancelled) }
        }
    }

    @Test func writingAReplyUsesOnlyTheUsersWords() async throws {
        let asked = Asked()
        let written = try await WhatsAppReplies.compose("tell her I'm stuck in traffic", for: message("1", "Where are you?"), recent: [],
                                                        knows: knows) { text, instructions in
            await asked.add(text, instructions)
            return "\"Traffic mein phasa hoon, 20 min 🙏\""
        }
        #expect(written == "Traffic mein phasa hoon, 20 min 🙏")
        let call = await asked.calls.first
        #expect(call?.text.hasSuffix("What the user wants to say: tell her I'm stuck in traffic") == true)
        #expect(call?.instructions.contains("only instruction") == true)
    }

    @Test func aWrittenReplyThatsEmptyOrTooLongIsntSent() async {
        for bad in ["", "   ", "\"\"", String(repeating: "word ", count: 400)] {
            await #expect(throws: WhatsAppReplies.Failure.nothingWritten) {
                try await WhatsAppReplies.compose("say hi", for: message("1", "Hey"), recent: [], knows: Knows()) { _, _ in bad }
            }
        }
    }
}

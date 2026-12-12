import CaseCore
import Foundation
@testable import Connections
import Testing

struct WhatsAppInboxTests {
    private let start = Date(timeIntervalSince1970: 1_765_450_000)

    private func message(_ id: String, chat: String = "priya@s.whatsapp.net", at seconds: Double = 0, text: String = "hi",
                         name: String? = nil, sender: String? = nil, group: Bool = false) -> WhatsAppMessage {
        WhatsAppMessage(id: id, chat: chat, chatName: name, sender: sender ?? chat, senderName: sender.map { _ in "Rahul" } ?? name,
                        isGroup: group, text: text, time: start + seconds)
    }

    @Test func messagesKeepTimeOrderEvenWhenTheyArriveLate() {
        var inbox = WhatsAppInbox()
        inbox.add(message("b", at: 20))
        inbox.add(message("c", at: 30))
        inbox.add(message("a", at: 10))
        inbox.add(message("same time", at: 20))
        #expect(inbox.messages(in: "priya@s.whatsapp.net", last: 10).map(\.id) == ["a", "b", "same time", "c"])
    }

    @Test func aMessageSeenTwiceIsKeptOnceWithItsLatestCopy() {
        var inbox = WhatsAppInbox()
        inbox.add(message("a", text: "first"))
        inbox.add(message("a", at: 5, text: "again"))
        #expect(inbox.messageCount == 1)
        #expect(inbox.messages(in: "priya@s.whatsapp.net", last: 5).map(\.text) == ["again"])
    }

    @Test func eachChatKeepsItsNewestMessagesOnly() {
        var inbox = WhatsAppInbox(mostPerChat: 3, most: 100)
        for i in 0..<10 { inbox.add(message("m\(i)", at: Double(i))) }
        #expect(inbox.messages(in: "priya@s.whatsapp.net", last: 10).map(\.id) == ["m7", "m8", "m9"])
        #expect(inbox.messageCount == 3)
    }

    @Test func theWholeInboxDropsTheOldestFirst() {
        var inbox = WhatsAppInbox(mostPerChat: 100, most: 5)
        inbox.add(message("old", chat: "a", at: 0))
        for i in 1...5 { inbox.add(message("new\(i)", chat: "b", at: Double(i))) }
        #expect(inbox.messageCount == 5)
        #expect(inbox.chats["a"] == nil, "a chat whose only message went is gone too")
        #expect(inbox.messages(in: "b", last: 10).count == 5)
    }

    @Test func chatsComeLatestFirstWithTheirNames() {
        var inbox = WhatsAppInbox()
        inbox.add(message("1", chat: "family@g.us", at: 10, name: "Family", sender: "rahul@s.whatsapp.net", group: true))
        inbox.add(message("2", chat: "priya@s.whatsapp.net", at: 20, name: "Priya Sharma"))
        inbox.add(message("3", chat: "family@g.us", at: 5, sender: "rahul@s.whatsapp.net", group: true))
        let chats = inbox.conversations()
        #expect(chats.map(\.id) == ["priya@s.whatsapp.net", "family@g.us"])
        #expect(chats[1].name == "Family", "a message without a name doesn't wipe the one known")
        #expect(chats[1].isGroup && chats[1].last?.id == "1")
    }

    @Test func aRenamedGroupTakesItsNewName() {
        var inbox = WhatsAppInbox()
        inbox.add(message("1", chat: "g@g.us", at: 1, name: "Goa 2026", group: true))
        inbox.add(message("2", chat: "g@g.us", at: 2, name: "Goa 2027", group: true))
        #expect(inbox.chats["g@g.us"]?.name == "Goa 2027")
    }

    @Test func searchMatchesWordsAnywhereIgnoringCaseAndAccents() {
        var inbox = WhatsAppInbox()
        inbox.add(message("1", at: 1, text: "Flight lands at 6:30 🛬"))
        inbox.add(message("2", chat: "g@g.us", at: 2, text: "Café booked for Saturday", name: "Goa trip", group: true))
        inbox.add(message("3", at: 3, text: "कल मिलते हैं"))
        inbox.add(message("4", at: 4, text: "the FLIGHT is late"))
        #expect(inbox.search("flight", last: 10).map(\.id) == ["1", "4"])
        #expect(inbox.search("cafe saturday", last: 10).map(\.id) == ["2"])
        #expect(inbox.search("goa", last: 10).map(\.id) == ["2"], "the chat's name counts")
        #expect(inbox.search("मिलते", last: 10).map(\.id) == ["3"])
        #expect(inbox.search("flight", last: 1).map(\.id) == ["4"], "the newest when there are more")
        #expect(inbox.search("  ", last: 10).isEmpty && inbox.search("?!", last: 10).isEmpty)
        #expect(inbox.search("missing words", last: 10).isEmpty)
    }

    @Test func oddLimitsAndUnknownChatsAreSafe() {
        var inbox = WhatsAppInbox()
        inbox.add(message("1"))
        #expect(inbox.messages(in: "nobody", last: 10).isEmpty)
        #expect(inbox.messages(in: "priya@s.whatsapp.net", last: 0).isEmpty)
        #expect(inbox.messages(in: "priya@s.whatsapp.net", last: -5).isEmpty)
        #expect(inbox.search("hi", last: -1).isEmpty)
    }

    @Test func messagesFiledUnderAHiddenIDJoinTheNumbersChatOnceItsKnown() {
        var inbox = WhatsAppInbox()
        inbox.add(message("1", chat: "98765@lid", at: 1, text: "Reached?", name: "Devansh"))
        inbox.add(message("2", chat: "98765@lid", at: 2, text: "Where are you"))
        inbox.add(message("3", chat: "9198@s.whatsapp.net", at: 3, text: "On my way"))
        var answer = message("4", chat: "9198@s.whatsapp.net", at: 4, text: "Ok")
        answer.chatLID = "98765@lid"
        inbox.add(answer)
        #expect(inbox.chats["98765@lid"] == nil)
        #expect(inbox.messages(in: "9198@s.whatsapp.net", last: 10).map(\.id) == ["1", "2", "3", "4"], "in time order")
        #expect(inbox.messages(in: "9198@s.whatsapp.net", last: 10).allSatisfy { $0.chat == "9198@s.whatsapp.net" })
        #expect(inbox.chats["9198@s.whatsapp.net"]?.name == "Devansh", "the name known under the hidden id comes along")
        #expect(inbox.messageCount == 4, "nothing counted twice")
    }

    @Test func joiningKeepsOneCopyAndIsSafeToRepeat() {
        var inbox = WhatsAppInbox()
        inbox.add(message("1", chat: "98765@lid", at: 1))
        var same = message("1", chat: "9198@s.whatsapp.net", at: 1)
        same.chatLID = "98765@lid"
        inbox.add(same)
        var next = message("2", chat: "9198@s.whatsapp.net", at: 2)
        next.chatLID = "98765@lid"
        inbox.add(next)
        #expect(inbox.messages(in: "9198@s.whatsapp.net", last: 10).map(\.id) == ["1", "2"])
        #expect(inbox.messageCount == 2)
    }

    @Test func forgettingEmptiesIt() {
        var inbox = WhatsAppInbox()
        for i in 0..<50 { inbox.add(message("m\(i)", chat: "c\(i % 5)", at: Double(i))) }
        inbox.removeAll()
        #expect(inbox.isEmpty && inbox.conversations().isEmpty && inbox.messageCount == 0)
    }

    @Test func tensOfThousandsOfMessagesStayWithinTheCaps() {
        var inbox = WhatsAppInbox()
        for i in 0..<25_000 {
            inbox.add(message("m\(i)", chat: "chat\(i % 300)@s.whatsapp.net", at: Double(i), text: "message \(i) about \(i % 7 == 0 ? "cricket" : "work")"))
        }
        #expect(inbox.messageCount == WhatsAppInbox.most)
        #expect(inbox.chats.values.reduce(0) { $0 + $1.messages.count } == WhatsAppInbox.most, "the count matches what's kept")
        #expect(inbox.chats.values.allSatisfy { $0.messages.count <= WhatsAppInbox.mostPerChat })
        let kept = inbox.chats.values.flatMap(\.messages).map(\.time).min()!
        #expect(kept == start + Double(25_000 - WhatsAppInbox.most), "exactly the oldest were dropped")
        #expect(inbox.conversations().first?.last?.id == "m24999")
        #expect(inbox.search("cricket", last: 50).count == 50)
    }
}

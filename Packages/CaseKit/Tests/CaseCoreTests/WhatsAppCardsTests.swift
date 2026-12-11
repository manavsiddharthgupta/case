import Foundation
@testable import CaseCore
import Testing

struct WhatsAppCardsTests {
    private let now = Date(timeIntervalSince1970: 1_765_500_000)

    private func message(_ id: String, chat: String = "priya@s.whatsapp.net", text: String = "Reached?", secondsAgo: Double = 10,
                         group: Bool = false, mentions: Bool = false, replies: Bool = false, mine: Bool = false, muted: Bool = false) -> WhatsAppMessage {
        WhatsAppMessage(id: id, chat: chat, sender: chat, senderName: "Priya", isGroup: group, fromMe: mine, mentionsMe: mentions,
                        repliesToMe: replies, text: text, time: now - secondsAgo, muted: muted)
    }

    @Test func directMessagesMakeACardButNotEverything() {
        #expect(WhatsAppCards.wantsCard(message("1"), at: now))
        #expect(!WhatsAppCards.wantsCard(message("1", mine: true), at: now), "the user's own")
        #expect(!WhatsAppCards.wantsCard(message("1", muted: true), at: now), "muted chats")
        #expect(!WhatsAppCards.wantsCard(message("1", group: true), at: now), "group chatter")
        #expect(WhatsAppCards.wantsCard(message("1", group: true, mentions: true), at: now), "unless they're mentioned")
        #expect(WhatsAppCards.wantsCard(message("1", group: true, replies: true), at: now), "or someone replied to them")
        #expect(!WhatsAppCards.wantsCard(message("1", group: true, mentions: true, muted: true), at: now), "a muted group even then")
    }

    @Test func oldMessagesFromAReconnectDontMakeCards() {
        #expect(WhatsAppCards.wantsCard(message("1", secondsAgo: WhatsAppCards.freshFor), at: now))
        #expect(!WhatsAppCards.wantsCard(message("1", secondsAgo: WhatsAppCards.freshFor + 1), at: now))
        #expect(!WhatsAppCards.wantsCard(message("1", secondsAgo: 6 * 3600), at: now))
        #expect(WhatsAppCards.wantsCard(message("1", secondsAgo: -30), at: now), "a phone clock a little ahead is fine")
    }

    @Test func oneCardPerChatTheOldestWaitingFirst() {
        var cards = WhatsAppCards()
        cards.receive(message("1", chat: "a"), at: now)
        cards.receive(message("2", chat: "b"), at: now)
        cards.receive(message("3", chat: "a", secondsAgo: 5), at: now)
        #expect(cards.cards.map(\.id) == ["a", "b"])
        #expect(cards.current?.message.id == "3", "a newer message in the same chat replaces the older one")
        #expect(cards.waitingBehind == 1)
    }

    @Test func anOlderMessageArrivingLateIsIgnored() {
        var cards = WhatsAppCards()
        cards.receive(message("1", secondsAgo: 30), at: now)
        let changed = cards.receive(message("0", secondsAgo: 60), at: now)
        #expect(!changed && cards.current?.message.id == "1")
    }

    @Test func aCardTheUserIsReplyingOnStaysPut() {
        for busy: WhatsAppCards.Reply in [.writing, .composing(meaning: "late"), .sending("Hi"), .sent("Hi")] {
            var cards = WhatsAppCards()
            cards.receive(message("1", secondsAgo: 30), at: now)
            cards.setReply(busy, in: "priya@s.whatsapp.net")
            let changed = cards.receive(message("2", secondsAgo: 5), at: now)
        #expect(!changed)
            #expect(cards.current?.message.id == "1" && cards.current?.reply == busy)
        }
        var failed = WhatsAppCards()
        failed.receive(message("1", secondsAgo: 30), at: now)
        failed.setReply(.failed("No network", retry: .send("Hi")), in: "priya@s.whatsapp.net")
        let changed = failed.receive(message("2", secondsAgo: 5), at: now)
        #expect(changed, "a failed one takes the newer message")
        #expect(failed.current?.reply == .choosing)
    }

    @Test func aMessageDuringAReplyWaitsAndGetsTheCardAfter() {
        var cards = WhatsAppCards()
        cards.receive(message("1", chat: "a", secondsAgo: 30), at: now)
        cards.receive(message("2", chat: "b", secondsAgo: 20), at: now)
        cards.setReply(.sending("On my way"), in: "a")
        cards.receive(message("3", chat: "a", text: "Also bring milk", secondsAgo: 5), at: now)
        cards.receive(message("4", chat: "a", text: "And bread", secondsAgo: 1), at: now)
        #expect(cards.current?.message.id == "1" && cards.current?.newer?.id == "4", "the newest one waits")
        cards.finish("a")
        #expect(cards.cards.map(\.id) == ["a", "b"], "it keeps its place in line")
        #expect(cards.current?.message.id == "4" && cards.current?.reply == .choosing && cards.current?.newer == nil)
        cards.finish("a")
        #expect(cards.cards.map(\.id) == ["b"], "with nothing newer the card closes")
        cards.finish("nope")
        #expect(cards.cards.map(\.id) == ["b"])
    }

    @Test func anOlderMessageDuringAReplyIsntKeptAsNewer() {
        var cards = WhatsAppCards()
        cards.receive(message("1", secondsAgo: 30), at: now)
        cards.setReply(.writing, in: "priya@s.whatsapp.net")
        cards.receive(message("0", secondsAgo: 60), at: now)
        #expect(cards.current?.newer == nil)
    }

    @Test func answeringOnThePhoneClosesTheCard() {
        var cards = WhatsAppCards()
        cards.receive(message("1", chat: "a"), at: now)
        cards.receive(message("2", chat: "b"), at: now)
        let changed = cards.receive(message("3", chat: "a", text: "Coming", mine: true), at: now)
        #expect(changed)
        #expect(cards.cards.map(\.id) == ["b"])
        let changedNothing = cards.receive(message("4", chat: "zzz", mine: true), at: now)
        #expect(!changedNothing, "a reply in a chat with no card changes nothing")
        cards.setReply(.writing, in: "b")
        cards.receive(message("5", chat: "b", text: "typed on the phone", mine: true), at: now)
        #expect(cards.cards.isEmpty, "even while writing in Case: they answered themselves")
    }

    @Test func casesOwnReplyEchoedBackDoesntCloseItsCard() {
        var cards = WhatsAppCards()
        cards.receive(message("1"), at: now)
        cards.setReply(.sending("On my way"), in: "priya@s.whatsapp.net")
        let changed = cards.receive(message("echo", text: "On my way", mine: true), at: now)
        #expect(!changed)
        #expect(cards.current?.reply == .sending("On my way"))
    }

    @Test func dismissingAndForgetting() {
        var cards = WhatsAppCards()
        for chat in ["a", "b", "c"] { cards.receive(message(chat, chat: chat), at: now) }
        cards.dismiss("b")
        cards.dismiss("nope")
        #expect(cards.cards.map(\.id) == ["a", "c"])
        cards.setReply(.writing, in: "nope")
        #expect(cards.card(for: "nope") == nil)
        cards.removeAll()
        #expect(cards.current == nil && cards.waitingBehind == 0)
    }

    @Test func aBusyEveningOfMessages() {
        var cards = WhatsAppCards()
        var made = Set<String>()
        for i in 0..<3000 {
            let chat = "chat\(i % 40)"
            let group = i % 4 == 0
            let item = message("m\(i)", chat: chat, secondsAgo: Double(3000 - i) / 20, group: group, mentions: group && i % 8 == 0,
                               mine: i % 13 == 0, muted: i % 17 == 0)
            cards.receive(item, at: now)
            if WhatsAppCards.wantsCard(item, at: now) { made.insert(chat) }
            if item.fromMe { made.remove(chat) }
        }
        #expect(Set(cards.cards.map(\.id)).count == cards.cards.count, "never two cards for one chat")
        #expect(cards.cards.allSatisfy { !$0.message.fromMe && !$0.message.muted })
        #expect(Set(cards.cards.map(\.id)) == made)
    }
}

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

    @Test func everyChatAndGroupMakesACardButNotEverything() {
        #expect(WhatsAppCards.wantsCard(message("1"), at: now))
        #expect(WhatsAppCards.wantsCard(message("1", group: true), at: now), "any group message, like the phone shows")
        #expect(WhatsAppCards.wantsCard(message("1", group: true, mentions: true), at: now))
        #expect(!WhatsAppCards.wantsCard(message("1", mine: true), at: now), "the user's own")
        #expect(!WhatsAppCards.wantsCard(message("1", group: true, mine: true), at: now), "the user's own in a group")
        #expect(!WhatsAppCards.wantsCard(message("1", muted: true), at: now), "muted chats")
        #expect(!WhatsAppCards.wantsCard(message("1", group: true, mentions: true, muted: true), at: now), "a muted group even when mentioned")
    }

    @Test func aBusyGroupKeepsOneCard() {
        var cards = WhatsAppCards()
        for i in 0..<50 { cards.receive(message("\(i)", chat: "family@g.us", text: "line \(i)", secondsAgo: Double(100 - i), group: true), at: now) }
        #expect(cards.cards.count == 1 && cards.current?.message.text == "line 49", "the newest line, not fifty cards")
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

    @Test func answeringOnThePhoneClosesTheCard() {
        var cards = WhatsAppCards()
        cards.receive(message("1", chat: "a"), at: now)
        cards.receive(message("2", chat: "b"), at: now)
        let changed = cards.receive(message("3", chat: "a", text: "Coming", mine: true), at: now)
        #expect(changed)
        #expect(cards.cards.map(\.id) == ["b"])
        let changedNothing = cards.receive(message("4", chat: "zzz", mine: true), at: now)
        #expect(!changedNothing, "a reply in a chat with no card changes nothing")
    }

    @Test func aReplyFromAnotherDeviceClosesItsCard() {
        var cards = WhatsAppCards()
        cards.receive(message("1"), at: now)
        let changed = cards.receive(message("echo", text: "On my way", mine: true), at: now)
        #expect(changed && cards.current == nil, "sent the same second still counts")
    }

    @Test func anOlderReplyArrivingLateLeavesANewerMessage() {
        var cards = WhatsAppCards()
        cards.receive(message("2", text: "Also bring milk", secondsAgo: 5), at: now)
        let changed = cards.receive(message("echo", text: "On my way", secondsAgo: 20, mine: true), at: now)
        #expect(!changed && cards.current?.message.id == "2", "the user hasn't answered the milk yet")
    }

    @Test func aReplyFromCaseAnswersOnlyWhatCameBeforeIt() {
        var cards = WhatsAppCards()
        cards.receive(message("1", chat: "a", secondsAgo: 30), at: now)
        cards.receive(message("2", chat: "b", secondsAgo: 30), at: now)
        let answeredA = cards.answered("a", upTo: now - 30)
        #expect(answeredA, "the message the user replied to")
        #expect(cards.cards.map(\.id) == ["b"])
        cards.receive(message("3", chat: "b", text: "Wait, which one?", secondsAgo: 5), at: now)
        let answeredB = cards.answered("b", upTo: now - 30)
        #expect(!answeredB, "it came in while the user was replying")
        #expect(cards.current?.message.id == "3")
        let answeredNothing = cards.answered("nope", upTo: now)
        #expect(!answeredNothing)
    }

    @Test func dismissingAndForgetting() {
        var cards = WhatsAppCards()
        for chat in ["a", "b", "c"] { cards.receive(message(chat, chat: chat), at: now) }
        cards.dismiss("b")
        cards.dismiss("nope")
        #expect(cards.cards.map(\.id) == ["a", "c"])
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

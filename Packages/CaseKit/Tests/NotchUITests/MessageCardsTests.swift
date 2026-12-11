import CaseCore
import Foundation
@testable import NotchUI
import Testing

@MainActor
final class MessageCardsWorld {
    let model = NotchModel()
    var free = true
    var keyboard = 0
    var sent: [(text: String, chat: String)] = []
    var sendFailure: (any Error)?
    var composed: [String] = []
    var composeFailure: (any Error)?
    var now = Date(timeIntervalSince1970: 1_765_500_000)

    lazy var cards: MessageCards = {
        var timing = MessageCards.Timing()
        timing.sentShowsFor = .milliseconds(60)
        timing.checkFreeEvery = .milliseconds(20)
        timing.retellAgeEvery = .milliseconds(30)
        let actions = MessageCards.Actions { [weak self] meaning, _ in
            guard let self else { throw CancellationError() }
            if let composeFailure { throw composeFailure }
            composed.append(meaning)
            return "Written: \(meaning)"
        } send: { [weak self] text, chat in
            guard let self else { throw CancellationError() }
            if let sendFailure { throw sendFailure }
            sent.append((text, chat))
        }
        let start = now
        return MessageCards(model: model, actions: actions, timing: timing, now: { [weak self] in self?.now ?? start }) { [weak self] in
            self?.free ?? false
        }
            takeKeyboard: { [weak self] in self?.keyboard += 1 } releaseKeyboard: { [weak self] in self?.keyboard -= 1 }
    }()

    func message(_ id: String, chat: String = "priya@s.whatsapp.net", text: String = "Reached?", mine: Bool = false) -> WhatsAppMessage {
        WhatsAppMessage(id: id, chat: chat, chatName: "Priya", sender: chat, senderName: "Priya", fromMe: mine, text: text, time: now - 5)
    }


    func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), sourceLocation: sourceLocation)
    }
}

@MainActor
struct MessageCardsTests {
    private let world = MessageCardsWorld()
    private var card: IncomingMessage? { world.model.messageCard }



    @Test func aMessageShowsACardWithWriteAReply() {
        world.cards.receive(world.message("1"))
        #expect(card?.sender == "Priya" && card?.text == "Reached?" && card?.app == "WhatsApp" && card?.time == "now")
        #expect(card?.reply == .choosing && world.cards.keys == .open)
    }

    @Test func aFailedSendCanBeTriedAgainWithTheSameWords() async {
        world.sendFailure = CocoaError(.fileNoSuchFile)
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.model.onSendWrittenReply("say I'm late")
        await world.until { if case .failed = card?.reply { true } else { false } }
        #expect(world.composed == ["say I'm late"])
        world.sendFailure = nil
        world.model.onRetryReply()
        await world.until { card?.reply == .sent("Written: say I'm late") }
        #expect(world.composed.count == 1, "the written words are sent again, not written again")
        #expect(world.sent.map(\.text) == ["Written: say I'm late"])
    }

    @Test func aReplyOnItsWayKeepsGoingWhileSteppedAside() async {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.model.onSendWrittenReply("on my way")
        world.free = false
        world.cards.stepAside()
        await world.until { world.sent.count == 1 }
    }

    @Test func aBusyNotchMakesTheCardWait() async {
        world.free = false
        world.cards.receive(world.message("1"))
        #expect(card == nil)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(card == nil, "still busy")
        world.free = true
        await world.until { card != nil }
    }




    @Test func writingAReplySendsWhatsWrittenStraightAway() async {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        #expect(card?.reply == .writing && world.cards.keys == .writing && world.keyboard == 1)
        world.model.onSendWrittenReply("   ")
        #expect(card?.reply == .writing, "nothing to say yet")
        world.model.onSendWrittenReply("tell her I'm late")
        #expect(world.keyboard == 0)
        await world.until { card?.reply == .sent("Written: tell her I'm late") }
        #expect(world.composed == ["tell her I'm late"] && world.sent.map(\.text) == ["Written: tell her I'm late"])
    }

    @Test func tryAgainWritesTheSameWordsAgainWithoutRetyping() async {
        world.composeFailure = CocoaError(.userCancelled)
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.model.onSendWrittenReply("say hi")
        await world.until { if case .failed = card?.reply { true } else { false } }
        #expect(world.sent.isEmpty)
        world.composeFailure = nil
        world.model.onRetryReply()
        await world.until { card?.reply == .sent("Written: say hi") }
        #expect(world.composed == ["say hi"])
    }

    @Test func aMessageThatCameInWhileReplyingShowsAfterTheReplyGoes() async {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.cards.receive(world.message("2", text: "Also bring milk"))
        #expect(card?.text == "Reached?", "the card doesn't change under the user")
        world.model.onSendWrittenReply("on my way")
        await world.until { card?.text == "Also bring milk" }
        #expect(card?.reply == .choosing)
    }

    @Test func aHiddenCardThatGoesAwayDoesntSwallowTheNextTap() {
        world.cards.receive(world.message("1"))
        _ = world.cards.hide()
        world.cards.receive(world.message("2", text: "answered on the phone", mine: true))
        #expect(!world.model.isMessageCardHidden && world.model.hiddenChat == nil)
        #expect(!world.cards.bringBack(), "⌥⌘ goes to the chat, not to a card that's gone")
    }

    @Test func theTimeMovesOnWhileTheCardShows() async {
        world.cards.receive(world.message("1"))
        #expect(card?.time == "now")
        world.now += 5 * 60
        await world.until { card?.time == "5 min" }
    }

    @Test func escapeWhileClaudeWritesItStopsItBeingSent() async {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.model.onSendWrittenReply("on my way")
        world.cards.dismiss()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(world.sent.isEmpty && card == nil)
    }

    @Test func escapeWhileWritingGoesBackAndGivesTheKeyboardBack() {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.cards.stopWriting()
        #expect(card?.reply == .choosing && world.keyboard == 0)
    }

    @Test func dismissingShowsTheNextCard() async {
        world.cards.receive(world.message("1", chat: "a"))
        world.cards.receive(world.message("2", chat: "b"))
        #expect(card?.id == "1" && card?.waiting == 1)
        world.cards.dismiss()
        #expect(card?.id == "2" && card?.waiting == 0)
        world.cards.dismiss()
        #expect(card == nil)
        world.cards.dismiss()
    }

    @Test func answeringOnThePhoneClosesTheCard() {
        world.cards.receive(world.message("1"))
        world.cards.receive(world.message("2", text: "coming", mine: true))
        #expect(card == nil)
    }

    @Test func hidingTucksItBehindTheDotUntilBroughtBack() {
        world.cards.receive(world.message("1"))
        #expect(world.cards.hide())
        #expect(card == nil && world.model.isMessageCardHidden && world.model.hiddenChat == .message)
        world.cards.receive(world.message("2", chat: "other"))
        #expect(card == nil, "a new message doesn't pull it back out")
        #expect(world.cards.bringBack())
        #expect(card?.id == "1" && card?.waiting == 1 && !world.model.isMessageCardHidden)
        #expect(!world.cards.bringBack(), "nothing left hidden")
        #expect(world.cards.hide() && world.cards.hide() == false, "hiding twice")
    }

    @Test func aHiddenWriteGivesTheKeyboardBackAndTakesItAgain() {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        _ = world.cards.hide()
        #expect(world.keyboard == 0)
        _ = world.cards.bringBack()
        #expect(world.keyboard == 1 && card?.reply == .writing)
    }

    @Test func steppingAsideForAChatComesBackAfter() async {
        world.cards.receive(world.message("1"))
        world.model.onWriteReply()
        world.free = false
        world.cards.stepAside()
        #expect(card == nil)
        #expect(world.cards.cards.current?.reply == .choosing, "a half-written reply is let go")
        world.free = true
        await world.until { card?.id == "1" }
    }


    @Test func unlinkingClearsEverything() {
        world.cards.receive(world.message("1", chat: "a"))
        world.cards.receive(world.message("2", chat: "b"))
        _ = world.cards.hide()
        world.cards.removeAll()
        #expect(card == nil && !world.model.isMessageCardHidden && world.model.hiddenChat == nil)
    }

    @Test func noCardMeansNoKeys() {
        #expect(world.cards.keys == nil)
        world.cards.receive(world.message("1"))
        #expect(world.cards.keys == .open)
    }
}

struct IncomingMessageTextTests {
    private let now = Date(timeIntervalSince1970: 1_765_500_000)

    private func message(_ kind: WhatsAppMessage.Kind, _ text: String = "") -> WhatsAppMessage {
        WhatsAppMessage(id: "1", chat: "c", sender: "s", kind: kind, text: text, time: now)
    }

    @Test func photosAndVoiceNotesSayWhatTheyAre() {
        #expect(IncomingMessage.text(of: message(.text, "Hi")) == "Hi")
        #expect(IncomingMessage.text(of: message(.photo)) == "Photo")
        #expect(IncomingMessage.text(of: message(.photo, "Look!")) == "Photo · Look!")
        #expect(IncomingMessage.text(of: message(.voice)) == "Voice message")
        #expect(IncomingMessage.text(of: message(.document, "ticket.pdf")) == "File · ticket.pdf")
        #expect(IncomingMessage.text(of: message(.sticker)) == "Sticker")
    }

    @Test func theTimeSaysNowOrMinutes() {
        #expect(IncomingMessage.age(of: now, now: now) == "now")
        #expect(IncomingMessage.age(of: now - 59, now: now) == "now")
        #expect(IncomingMessage.age(of: now - 60, now: now) == "1 min")
        #expect(IncomingMessage.age(of: now - 299, now: now) == "4 min")
        #expect(IncomingMessage.age(of: now + 30, now: now) == "now", "a clock a little ahead")
    }

    @Test func aGroupMessageNamesTheGroupAndThePerson() {
        let message = WhatsAppMessage(id: "1", chat: "g@g.us", chatName: "Goa trip", sender: "r", senderName: "Rahul", isGroup: true,
                                      mentionsMe: true, text: "@you hotel?", time: now)
        let shown = IncomingMessage(WhatsAppCards.Card(message: message), waiting: 2, now: now)
        #expect(shown.sender == "Rahul" && shown.group == "Goa trip" && shown.waiting == 2)
        #expect(shown.context == "WhatsApp · in Goa trip · now · 2 more")
    }
}

struct MessageCardKeysTests {
    @Test func escapeDismissesOrGoesBackFromWriting() {
        #expect(EscapeKey.action(in: NotchKeyState(mode: .resting, messageCard: .open)) == .dismissMessage)
        #expect(EscapeKey.action(in: NotchKeyState(mode: .resting, messageCard: .writing)) == .stopWritingReply)
        #expect(EscapeKey.isTaken(in: NotchKeyState(mode: .resting, messageCard: .open)), "Esc is caught while a card shows")
        #expect(EscapeKey.action(in: NotchKeyState(mode: .resting, isConfirming: true, messageCard: .open)) == .answerNo, "an approval card comes first")
        #expect(EscapeKey.action(in: NotchKeyState(mode: .resting, windowIsKey: true, messageCard: .open)) == .leave, "the window keeps its Esc")
    }

    @Test func upHidesACardButNotWhileTypingSomething() {
        #expect(UpArrowKey.hides(in: NotchKeyState(mode: .resting, messageCard: .open), draft: ""))
        #expect(UpArrowKey.hides(in: NotchKeyState(mode: .resting, messageCard: .writing), draft: ""))
        #expect(!UpArrowKey.hides(in: NotchKeyState(mode: .resting, messageCard: .writing), draft: "tell her"), "↑ moves the cursor")
        #expect(!UpArrowKey.hides(in: NotchKeyState(mode: .resting, isConfirming: true, messageCard: .open), draft: ""))
        #expect(!UpArrowKey.hides(in: NotchKeyState(mode: .resting), draft: ""), "nothing to hide")
    }

    @MainActor @Test func aHiddenCardIsToldAboutBeforeAHiddenChat() {
        let model = NotchModel()
        model.exchanges = [Exchange(question: "hi")]
        model.mode = .conversation
        model.hide()
        #expect(model.hiddenChat == .answering)
        model.isMessageCardHidden = true
        #expect(model.hiddenChat == .message)
        #expect(HiddenChat.message.label.contains("message is waiting"))
    }
}

@testable import NotchUI
import Testing

@MainActor
struct HideChatTests {
    private func model(_ mode: NotchModel.Mode, answering: Bool = false) -> NotchModel {
        let model = NotchModel()
        var exchange = Exchange(question: "What's the weather in Delhi?")
        exchange.status = answering ? .working : .done
        model.exchanges = [exchange]
        model.mode = mode
        return model
    }

    private func hides(_ mode: NotchModel.Mode, draft: String = "", onboarding: Bool = false, windowIsKey: Bool = false,
                       confirming: Bool = false, chat: Bool = true) -> Bool {
        UpArrowKey.hides(in: .init(mode: mode, isOnboarding: onboarding, windowIsKey: windowIsKey, isConfirming: confirming, hasChat: chat),
                         draft: draft)
    }

    @Test func upHidesAnOpenChat() {
        #expect(hides(.conversation))
        #expect(hides(.hint("Didn't catch that")))
        #expect(hides(.typing))
    }

    @Test func upMovesTheCursorWhileYouAreTyping() {
        #expect(!hides(.typing, draft: "call Rahul"))
        #expect(!hides(.typing, draft: "first line\nsecond"))
    }

    @Test func upIsLeftAloneWhenThereIsNothingToHide() {
        #expect(!hides(.resting))
        #expect(!hides(.typing, chat: false), "an empty box with no chat just closes with Esc")
        #expect(!hides(.hint("Case is still starting"), chat: false))
        #expect(!hides(.listening))
        #expect(!hides(.notice(Notice(.copied, title: "copied", detail: "", picture: nil))))
        #expect(!hides(.setup(.held(question: "Hi", detail: ""))))
    }

    @Test func upIsLeftAloneWhileSomethingNeedsYou() {
        #expect(!hides(.conversation, confirming: true), "a question must be answered first")
        #expect(!hides(.conversation, onboarding: true))
    }

    @Test func theWindowKeepsItsOwnUp() {
        #expect(!hides(.conversation, windowIsKey: true))
    }

    @Test func hidingKeepsTheChatAndComesBackTheSame() {
        let model = model(.conversation)
        model.hide()
        #expect(model.mode == .resting)
        #expect(model.exchanges.count == 1)
        #expect(model.hidden == .conversation)
        #expect(model.bringBack() == .conversation)
        #expect(model.mode == .conversation)
        #expect(model.hidden == nil)
        #expect(model.bringBack() == nil, "a second tap does what it always did")
    }

    @Test func anEmptyTypingBoxComesBackAsTheTypingBox() {
        let model = model(.typing)
        #expect(hides(model.mode, draft: model.draft))
        model.hide()
        #expect(model.hidden == .typing)
        #expect(model.bringBack() == .typing)
        #expect(model.mode == .typing)
    }

    @Test func aBoxWithWordsInItIsNeverHidden() {
        let model = model(.typing)
        model.draft = "half a thought"
        #expect(!hides(model.mode, draft: model.draft), "↑ moves the cursor instead, so the words can't be lost")
    }

    @Test func aHintComesBackAsTheChat() {
        let model = model(.hint("Didn't catch that"))
        model.hide()
        #expect(model.bringBack() == .conversation, "a hint lasts seconds, so it isn't brought back")
    }

    @Test func theDotIsGreyWhileAnsweringAndAmberWhenDone() {
        let model = model(.conversation, answering: true)
        #expect(model.hiddenChat == nil, "nothing is hidden yet")
        model.hide()
        #expect(model.hiddenChat == .answering)
        model.exchanges[0].status = .done
        #expect(model.hiddenChat == .ready)
        #expect(model.hidden == .conversation, "a finished answer stays hidden until you bring it back")
    }

    @Test func endingTheChatForgetsWhatWasHidden() {
        let model = model(.conversation)
        model.hide()
        model.exchanges = []
        #expect(model.hidden == nil)
        #expect(model.hiddenChat == nil, "the dot goes away with the chat")
        #expect(model.bringBack() == nil)
    }

    @Test func aFailedAnswerShowsAsReady() {
        let model = model(.conversation, answering: true)
        model.hide()
        model.exchanges[0].status = .failed("Claude couldn't be reached")
        #expect(model.hiddenChat == .ready)
    }

    @Test func nothingIsHiddenWithoutAChatOrFromRest() {
        let empty = NotchModel()
        empty.mode = .typing
        empty.hide()
        #expect(empty.hidden == nil)
        #expect(empty.mode == .typing)
        let resting = model(.resting)
        resting.hide()
        #expect(resting.hidden == nil)
    }

    @Test func startingSomethingNewForgetsTheHiddenChat() {
        let model = model(.conversation)
        model.hide()
        model.forgetHidden()
        #expect(model.bringBack() == nil)
        #expect(model.mode == .resting)
    }

    @Test func escWhileHiddenLeavesTheChatAlone() {
        let model = model(.conversation)
        model.hide()
        #expect(EscapeKey.action(in: .init(mode: model.mode, hasChat: true)) == .leave)
        #expect(!EscapeKey.isTaken(in: .init(mode: model.mode, hasChat: true)))
    }

    @Test func upIsFreeAgainOnceHidden() {
        let model = model(.conversation)
        model.hide()
        #expect(!UpArrowKey.hides(in: .init(mode: model.mode, hasChat: true), draft: ""))
    }
}

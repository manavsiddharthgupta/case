@testable import NotchUI
import Testing

struct EscapeKeyTests {
    private let notice = NotchModel.Mode.notice(Notice(.copied, title: "copied", detail: "", picture: nil))

    private func action(_ mode: NotchModel.Mode, onboarding: Bool = false, windowIsKey: Bool = false, confirming: Bool = false,
                        chat: Bool = false, answering: Bool = false) -> EscapeKey.Action {
        EscapeKey.action(in: .init(mode: mode, isOnboarding: onboarding, windowIsKey: windowIsKey, isConfirming: confirming,
                                   hasChat: chat, isAnswering: answering))
    }

    @Test func typingCloses() {
        #expect(action(.typing) == .closeTyping)
        #expect(action(.typing, chat: true) == .dismissChat, "over a chat, one Esc ends it")
        #expect(action(.typing, chat: true, answering: true) == .dismissChat, "and ending it stops the answer")
    }

    @Test func anAnswerIsStoppedBeforeTheChatEnds() {
        #expect(action(.conversation, chat: true, answering: true) == .stopAnswer)
        #expect(action(.conversation, chat: true) == .dismissChat)
    }

    @Test func listeningIsCancelled() {
        #expect(action(.listening) == .cancelListening)
    }

    @Test func aHintEndsTheChat() {
        #expect(action(.hint("Didn't catch that"), chat: true) == .dismissChat)
    }

    @Test func aNoticeCloses() {
        #expect(action(notice) == .closeNotice)
    }

    @Test func aQuestionIsAnsweredNoWhereverEscIsPressed() {
        #expect(action(.conversation, confirming: true) == .answerNo)
        #expect(action(.conversation, windowIsKey: true, confirming: true) == .answerNo)
    }

    @Test func theWindowKeepsItsOwnEsc() {
        #expect(action(.conversation, windowIsKey: true, chat: true) == .leave)
        #expect(action(.typing, windowIsKey: true) == .leave)
        #expect(!EscapeKey.isTaken(in: .init(mode: .conversation, windowIsKey: true, hasChat: true)))
    }

    @Test func aRestingNotchLeavesEscAlone() {
        #expect(action(.resting) == .leave)
        #expect(action(.resting, chat: true, answering: true) == .leave)
        #expect(!EscapeKey.isTaken(in: .init(mode: .resting)))
    }

    @Test func onboardingOnlyLetsGoOfTypingAndListening() {
        #expect(action(.typing, onboarding: true, chat: true) == .closeTyping)
        #expect(action(.listening, onboarding: true) == .cancelListening)
        #expect(action(.hint("Skip that?"), onboarding: true) == .backToConversation)
        #expect(action(.conversation, onboarding: true, chat: true) == .leave)
        #expect(action(notice, onboarding: true) == .leave)
    }

    @Test(arguments: [NotchModel.Mode.listening, .typing, .conversation, .hint("x")])
    func escIsTakenFromOtherAppsWhileCaseShowsSomething(_ mode: NotchModel.Mode) {
        #expect(EscapeKey.isTaken(in: .init(mode: mode, hasChat: true)))
    }
}

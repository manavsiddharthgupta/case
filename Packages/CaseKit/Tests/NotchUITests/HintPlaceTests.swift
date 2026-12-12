import CaseCore
@testable import NotchUI
import Testing

struct HintPlaceTests {
    @Test func aHintGoesInTheChatOnlyWhenTheChatIsOnScreen() {
        typealias Mode = NotchModel.Mode
        #expect(Mode.hintGoesInChat(now: .conversation, before: .resting, hasChat: true))
        #expect(Mode.hintGoesInChat(now: .listening, before: .conversation, hasChat: true), "listening ended in a chat")
        #expect(Mode.hintGoesInChat(now: .typing, before: .conversation, hasChat: true))
        #expect(!Mode.hintGoesInChat(now: .listening, before: .resting, hasChat: true), "started from a closed notch")
        #expect(!Mode.hintGoesInChat(now: .listening, before: .resting, hasChat: false))
        #expect(!Mode.hintGoesInChat(now: .conversation, before: .conversation, hasChat: false), "no chat to show it in")
        #expect(!Mode.hintGoesInChat(now: .resting, before: .conversation, hasChat: true))
        #expect(!Mode.hintGoesInChat(now: .hint("x"), before: .conversation, hasChat: true))
        #expect(!Mode.hintGoesInChat(now: .notice(Notice(.copied, title: "copied")), before: .conversation, hasChat: true))
    }
}

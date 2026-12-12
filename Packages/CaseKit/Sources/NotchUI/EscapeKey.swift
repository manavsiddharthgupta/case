public struct NotchKeyState: Equatable {
    public var mode: NotchModel.Mode
    public var isOnboarding: Bool
    public var windowIsKey: Bool
    public var isConfirming: Bool
    public var hasChat: Bool
    public var isAnswering: Bool
    public var showsMessageCard: Bool

    public init(mode: NotchModel.Mode, isOnboarding: Bool = false, windowIsKey: Bool = false, isConfirming: Bool = false,
                hasChat: Bool = false, isAnswering: Bool = false, showsMessageCard: Bool = false) {
        self.mode = mode
        self.isOnboarding = isOnboarding
        self.windowIsKey = windowIsKey
        self.isConfirming = isConfirming
        self.hasChat = hasChat
        self.isAnswering = isAnswering
        self.showsMessageCard = showsMessageCard
    }
}

public enum EscapeKey {
    public enum Action: Equatable {
        case leave, answerNo, closeNotice, cancelListening, closeTyping, stopAnswer, dismissChat, backToConversation
        case dismissMessage
    }

    public static func action(in state: NotchKeyState) -> Action {
        if state.isConfirming { return .answerNo }
        if state.windowIsKey { return .leave }
        if state.showsMessageCard { return .dismissMessage }
        if state.isOnboarding {
            return switch state.mode {
            case .listening: .cancelListening
            case .typing: .closeTyping
            case .hint: .backToConversation
            default: .leave
            }
        }
        return switch state.mode {
        case .notice: .closeNotice
        case .listening: .cancelListening
        case .typing: state.hasChat ? .dismissChat : .closeTyping
        case .conversation: state.isAnswering ? .stopAnswer : .dismissChat
        case .hint: .dismissChat
        case .resting, .setup: .leave
        }
    }

    public static func isTaken(in state: NotchKeyState) -> Bool {
        !state.windowIsKey && action(in: state) != .leave
    }
}

public enum UpArrowKey {
    // draft is what's typed in the chat's box.
    public static func hides(in state: NotchKeyState, draft: String) -> Bool {
        guard !state.windowIsKey, !state.isConfirming, !state.isOnboarding else { return false }
        if state.showsMessageCard { return true }
        guard state.hasChat else { return false }
        return switch state.mode {
        case .conversation, .hint: true
        case .typing: draft.isEmpty
        case .resting, .listening, .notice, .setup: false
        }
    }
}

public struct NotchKeyState: Equatable {
    // A message card on screen, as far as keys care.
    public enum MessageCard: Equatable {
        case open, writing
    }

    public var mode: NotchModel.Mode
    public var isOnboarding: Bool
    public var windowIsKey: Bool
    public var isConfirming: Bool
    public var hasChat: Bool
    public var isAnswering: Bool
    public var messageCard: MessageCard?

    public init(mode: NotchModel.Mode, isOnboarding: Bool = false, windowIsKey: Bool = false, isConfirming: Bool = false,
                hasChat: Bool = false, isAnswering: Bool = false, messageCard: MessageCard? = nil) {
        self.mode = mode
        self.isOnboarding = isOnboarding
        self.windowIsKey = windowIsKey
        self.isConfirming = isConfirming
        self.hasChat = hasChat
        self.isAnswering = isAnswering
        self.messageCard = messageCard
    }
}

public enum EscapeKey {
    public enum Action: Equatable {
        case leave, answerNo, closeNotice, cancelListening, closeTyping, stopAnswer, dismissChat, backToConversation
        case dismissMessage, stopWritingReply
    }

    public static func action(in state: NotchKeyState) -> Action {
        if state.isConfirming { return .answerNo }
        if state.windowIsKey { return .leave }
        if let card = state.messageCard { return card == .writing ? .stopWritingReply : .dismissMessage }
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
    // draft is what's typed in the box the user is in: the chat's, or a message card's reply.
    public static func hides(in state: NotchKeyState, draft: String) -> Bool {
        guard !state.windowIsKey, !state.isConfirming, !state.isOnboarding else { return false }
        if let card = state.messageCard { return card != .writing || draft.isEmpty }
        guard state.hasChat else { return false }
        return switch state.mode {
        case .conversation, .hint: true
        case .typing: draft.isEmpty
        case .resting, .listening, .notice, .setup: false
        }
    }
}

public enum EscapeKey {
    public enum Action: Equatable {
        case leave, answerNo, closeNotice, cancelListening, closeTyping, stopAnswer, dismissChat, backToConversation
    }

    public struct State: Equatable {
        public var mode: NotchModel.Mode
        public var isOnboarding: Bool
        public var windowIsKey: Bool
        public var isConfirming: Bool
        public var hasChat: Bool
        public var isAnswering: Bool

        public init(mode: NotchModel.Mode, isOnboarding: Bool = false, windowIsKey: Bool = false, isConfirming: Bool = false,
                    hasChat: Bool = false, isAnswering: Bool = false) {
            self.mode = mode
            self.isOnboarding = isOnboarding
            self.windowIsKey = windowIsKey
            self.isConfirming = isConfirming
            self.hasChat = hasChat
            self.isAnswering = isAnswering
        }
    }

    public static func action(in state: State) -> Action {
        if state.isConfirming { return .answerNo }
        if state.windowIsKey { return .leave }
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

    public static func isTaken(in state: State) -> Bool {
        !state.windowIsKey && action(in: state) != .leave
    }
}

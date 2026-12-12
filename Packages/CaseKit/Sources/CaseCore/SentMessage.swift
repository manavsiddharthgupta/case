// A message Case sent for the user during a chat, shown in the answer the way the user's own message shows in a chat.
public struct SentMessage: Sendable, Equatable {
    public var app: String
    public var chat: String
    public var to: String
    public var text: String

    public init(app: String, chat: String, to: String, text: String) {
        self.app = app
        self.chat = chat
        self.to = to
        self.text = text
    }
}

public typealias ReportSent = @Sendable (SentMessage) async -> Void

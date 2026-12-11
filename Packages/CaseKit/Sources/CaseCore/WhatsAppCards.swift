import Foundation

// Which WhatsApp messages get a card in the notch, and where each card is. One card per chat, the oldest waiting
// first; it stays until the user dismisses it, replies, or answers on their phone.
public struct WhatsAppCards: Sendable, Equatable {
    public struct Card: Sendable, Equatable, Identifiable {
        public var message: WhatsAppMessage
        public var reply = Reply.choosing
        // A message that came in the same chat while the user was replying; it gets the card once the reply is sent.
        public var newer: WhatsAppMessage?

        public init(message: WhatsAppMessage, reply: Reply = .choosing, newer: WhatsAppMessage? = nil) {
            self.message = message
            self.reply = reply
            self.newer = newer
        }

        public var id: String { message.chat }
    }

    // What Try again does after a failure: write the user's words up again, or send the same words again.
    public enum Retry: Sendable, Equatable {
        case compose(meaning: String)
        case send(String)
    }

    public enum Reply: Sendable, Equatable {
        case choosing
        case writing
        case composing(meaning: String)
        case sending(String)
        case sent(String)
        case failed(String, retry: Retry)

        // Once the user started replying, a new message in the chat doesn't change the card under them.
        var isBusy: Bool {
            switch self {
            case .choosing, .failed: false
            case .writing, .composing, .sending, .sent: true
            }
        }
    }

    // Messages older than this, like those WhatsApp hands over when Case reconnects, never make a card.
    public static let freshFor: TimeInterval = 5 * 60

    public private(set) var cards: [Card] = []

    public init() {}

    public var current: Card? { cards.first }
    public var waitingBehind: Int { max(cards.count - 1, 0) }

    public static func wantsCard(_ message: WhatsAppMessage, at now: Date) -> Bool {
        guard !message.fromMe, !message.muted, now.timeIntervalSince(message.time) <= freshFor else { return false }
        return !message.isGroup || message.mentionsMe || message.repliesToMe
    }

    // What changed for the user. A message they sent themselves, from any device, closes that chat's card.
    @discardableResult
    public mutating func receive(_ message: WhatsAppMessage, at now: Date) -> Bool {
        if message.fromMe {
            guard let index = index(of: message.chat), !isCasesOwnReply(message, cards[index]) else { return false }
            cards.remove(at: index)
            return true
        }
        guard Self.wantsCard(message, at: now) else { return false }
        guard let index = index(of: message.chat) else {
            cards.append(Card(message: message))
            return true
        }
        guard message.time >= cards[index].message.time else { return false }
        guard !cards[index].reply.isBusy else {
            cards[index].newer = message
            return false
        }
        cards[index] = Card(message: message)
        return true
    }

    public mutating func dismiss(_ chat: String) {
        if let index = index(of: chat) { cards.remove(at: index) }
    }

    // The reply went: the card closes, or shows a message that came in meanwhile, in its place in line.
    public mutating func finish(_ chat: String) {
        guard let index = index(of: chat) else { return }
        if let newer = cards[index].newer { cards[index] = Card(message: newer) } else { cards.remove(at: index) }
    }

    public mutating func removeAll() {
        cards = []
    }

    public mutating func setReply(_ reply: Reply, in chat: String) {
        guard let index = index(of: chat) else { return }
        cards[index].reply = reply
    }

    public func card(for chat: String) -> Card? {
        index(of: chat).map { cards[$0] }
    }

    private func index(of chat: String) -> Int? {
        cards.firstIndex { $0.message.chat == chat }
    }

    // The copy of a reply Case is sending, if WhatsApp echoes it, isn't the user answering on their phone.
    private func isCasesOwnReply(_ message: WhatsAppMessage, _ card: Card) -> Bool {
        switch card.reply {
        case .sending(let text), .sent(let text): message.text == text
        default: false
        }
    }
}

import Foundation

// Which WhatsApp messages get a heads-up card in the notch, and in what order. One card per chat, the oldest waiting
// first; it stays until the user dismisses it or replies, from Case or from any of their devices.
public struct WhatsAppCards: Sendable, Equatable {
    public struct Card: Sendable, Equatable, Identifiable {
        public var message: WhatsAppMessage

        public init(message: WhatsAppMessage) {
            self.message = message
        }

        public var id: String { message.chat }
    }

    // Messages older than this, like those WhatsApp hands over when Case reconnects, never make a card.
    public static let freshFor: TimeInterval = 5 * 60

    public private(set) var cards: [Card] = []

    public init() {}

    public var current: Card? { cards.first }
    public var waitingBehind: Int { max(cards.count - 1, 0) }

    // Every chat and group the user hasn't muted, as their phone shows them.
    public static func wantsCard(_ message: WhatsAppMessage, at now: Date) -> Bool {
        !message.fromMe && !message.muted && now.timeIntervalSince(message.time) <= freshFor
    }

    // What changed for the user. A message they sent from another device closes that chat's card, unless the card's
    // message came after it.
    @discardableResult
    public mutating func receive(_ message: WhatsAppMessage, at now: Date) -> Bool {
        if message.fromMe {
            guard let index = index(of: message.chat), cards[index].message.time <= message.time else { return false }
            cards.remove(at: index)
            return true
        }
        guard Self.wantsCard(message, at: now) else { return false }
        guard let index = index(of: message.chat) else {
            cards.append(Card(message: message))
            return true
        }
        guard message.time >= cards[index].message.time else { return false }
        cards[index] = Card(message: message)
        return true
    }

    public mutating func dismiss(_ chat: String) {
        if let index = index(of: chat) { cards.remove(at: index) }
    }

    // A reply went to the chat: its card goes, unless its message is newer than what the user was answering.
    @discardableResult
    public mutating func answered(_ chat: String, upTo time: Date) -> Bool {
        guard let index = index(of: chat), cards[index].message.time <= time else { return false }
        cards.remove(at: index)
        return true
    }

    public mutating func removeAll() {
        cards = []
    }

    private func index(of chat: String) -> Int? {
        cards.firstIndex { $0.message.chat == chat }
    }
}

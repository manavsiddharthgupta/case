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

    public static func wantsCard(_ message: WhatsAppMessage, at now: Date) -> Bool {
        guard !message.fromMe, !message.muted, now.timeIntervalSince(message.time) <= freshFor else { return false }
        return !message.isGroup || message.mentionsMe || message.repliesToMe
    }

    // What changed for the user. A message they sent themselves, from Case or any device, closes that chat's card.
    @discardableResult
    public mutating func receive(_ message: WhatsAppMessage, at now: Date) -> Bool {
        if message.fromMe {
            guard let index = index(of: message.chat) else { return false }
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

    public mutating func removeAll() {
        cards = []
    }

    private func index(of chat: String) -> Int? {
        cards.firstIndex { $0.message.chat == chat }
    }
}

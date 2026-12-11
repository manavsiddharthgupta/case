import CaseCore
import Foundation

// The WhatsApp messages Case has seen since it connected, kept only in memory: the newest per chat, and a cap on
// the whole so a busy day can't fill memory.
public struct WhatsAppInbox: Sendable, Equatable {
    public struct Chat: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String?
        public var isGroup: Bool
        public var messages: [WhatsAppMessage]

        public var last: WhatsAppMessage? { messages.last }
    }

    public static let mostPerChat = 200
    public static let most = 10_000

    public private(set) var chats: [String: Chat] = [:]
    private var count = 0
    private let mostPerChat: Int
    private let most: Int

    public init(mostPerChat: Int = mostPerChat, most: Int = most) {
        self.mostPerChat = mostPerChat
        self.most = most
    }

    public var isEmpty: Bool { count == 0 }
    public var messageCount: Int { count }

    // A message seen twice, like one sent from the phone and echoed back, is kept once, its latest copy winning.
    public mutating func add(_ message: WhatsAppMessage) {
        if let lid = message.chatLID, lid != message.chat { join(lid, into: message.chat) }
        var chat = chats[message.chat] ?? Chat(id: message.chat, name: nil, isGroup: message.isGroup, messages: [])
        if let name = message.chatName { chat.name = name }
        if let same = chat.messages.firstIndex(where: { $0.id == message.id }) {
            chat.messages.remove(at: same)
            count -= 1
        }
        let place = chat.messages.lastIndex { $0.time <= message.time }.map { $0 + 1 } ?? 0
        chat.messages.insert(message, at: place)
        count += 1
        let extra = chat.messages.count - mostPerChat
        if extra > 0 {
            chat.messages.removeFirst(extra)
            count -= extra
        }
        chats[chat.id] = chat
        while count > most { dropOldest() }
    }

    // WhatsApp named this chat by a hidden id before it said whose number it is: what came under that id moves over.
    private mutating func join(_ lid: String, into chat: String) {
        guard let old = chats.removeValue(forKey: lid) else { return }
        count -= old.messages.count
        for message in old.messages {
            var moved = message
            moved.chat = chat
            moved.chatLID = nil
            add(moved)
        }
        if chats[chat]?.name == nil, let name = old.name { chats[chat]?.name = name }
    }

    // Chats with something in them, the latest first.
    public func conversations() -> [Chat] {
        chats.values.filter { $0.last != nil }.sorted { ($0.last?.time ?? .distantPast) > ($1.last?.time ?? .distantPast) }
    }

    public func messages(in chat: String, last limit: Int) -> [WhatsAppMessage] {
        Array((chats[chat]?.messages ?? []).suffix(max(limit, 0)))
    }

    // Messages with every word, in any chat, oldest first. Case, accents and punctuation don't matter.
    public func search(_ query: String, last limit: Int) -> [WhatsAppMessage] {
        let words = Self.words(query)
        guard !words.isEmpty else { return [] }
        let found = chats.values.flatMap(\.messages).filter { message in
            let text = Self.folded([message.text, message.senderName ?? "", chats[message.chat]?.name ?? ""].joined(separator: " "))
            return words.allSatisfy(text.contains)
        }
        return Array(found.sorted { $0.time < $1.time }.suffix(max(limit, 0)))
    }

    public mutating func removeAll() {
        chats = [:]
        count = 0
    }

    private mutating func dropOldest() {
        guard let oldest = chats.values.min(by: { ($0.messages.first?.time ?? .distantFuture) < ($1.messages.first?.time ?? .distantFuture) }),
              !oldest.messages.isEmpty else { return }
        var chat = oldest
        chat.messages.removeFirst()
        count -= 1
        chats[chat.id] = chat.messages.isEmpty ? nil : chat
    }

    public static func words(_ text: String) -> [String] {
        folded(text).split(separator: " ").map(String.init)
    }

    public static func folded(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .map { $0.isLetter || $0.isNumber ? $0 : " " })
    }
}

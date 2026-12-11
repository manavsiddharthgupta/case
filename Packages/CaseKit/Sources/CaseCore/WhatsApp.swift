import Foundation

// What the WhatsApp helper (Helpers/WhatsApp) says, one JSON line each.
public enum WhatsAppEvent: Equatable, Sendable {
    public enum LinkFailure: String, Sendable {
        case timeout, offline, error
    }

    case notLinked
    case code(String)
    case connected(number: String)
    case linkFailed(LinkFailure)
    case loggedOut
    case disconnected
    case message(WhatsAppMessage)
    case sent(id: String)
    case sendFailed(id: String, reason: String)
    case contacts(id: String, [WhatsAppContact])
    case failed(String)

    public init?(line: some StringProtocol) {
        guard let data = line.data(using: .utf8), let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        guard let event = Self.event(raw) else { return nil }
        self = event
    }

    private static func event(_ raw: Raw) -> WhatsAppEvent? {
        switch raw.event {
        case "notLinked": .notLinked
        case "qr": raw.code.flatMap { $0.isEmpty ? nil : .code($0) }
        case "connected": .connected(number: raw.number ?? "")
        case "linkFailed": .linkFailed(raw.reason.flatMap(LinkFailure.init) ?? .error)
        case "loggedOut": .loggedOut
        case "disconnected": .disconnected
        case "message": raw.message.map { .message($0) }
        case "sent": raw.id.map { .sent(id: $0) }
        case "sendFailed": raw.id.map { .sendFailed(id: $0, reason: raw.reason ?? "") }
        case "contacts": raw.id.map { .contacts(id: $0, raw.contacts ?? []) }
        case "error": .failed(raw.reason ?? "")
        default: nil
        }
    }

    private struct Raw: Decodable {
        var event: String
        var code: String?
        var number: String?
        var reason: String?
        var id: String?
        var message: WhatsAppMessage?
        var contacts: [WhatsAppContact]?
    }
}

public struct WhatsAppMessage: Equatable, Sendable, Decodable {
    public enum Kind: String, Sendable, Decodable {
        case text, photo, voice, audio, video, document, sticker, location, contact
    }

    public var id: String
    public var chat: String
    public var chatName: String?
    // The hidden id (a LID) the chat came under, when the helper swapped it for the number.
    public var chatLID: String?
    public var sender: String
    public var senderName: String?
    public var isGroup: Bool
    public var fromMe: Bool
    public var mentionsMe: Bool
    public var repliesToMe: Bool
    public var kind: Kind
    public var text: String
    public var time: Date
    public var muted: Bool

    public init(id: String, chat: String, chatName: String? = nil, chatLID: String? = nil, sender: String, senderName: String? = nil,
                isGroup: Bool = false, fromMe: Bool = false, mentionsMe: Bool = false, repliesToMe: Bool = false, kind: Kind = .text,
                text: String = "", time: Date, muted: Bool = false) {
        self.id = id
        self.chat = chat
        self.chatName = chatName
        self.chatLID = chatLID
        self.sender = sender
        self.senderName = senderName
        self.isGroup = isGroup
        self.fromMe = fromMe
        self.mentionsMe = mentionsMe
        self.repliesToMe = repliesToMe
        self.kind = kind
        self.text = text
        self.time = time
        self.muted = muted
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        chat = try values.decode(String.self, forKey: .chat)
        chatName = try values.decodeIfPresent(String.self, forKey: .chatName).flatMap { $0.isEmpty ? nil : $0 }
        chatLID = try values.decodeIfPresent(String.self, forKey: .chatLid).flatMap { $0.isEmpty ? nil : $0 }
        sender = try values.decode(String.self, forKey: .sender)
        senderName = try values.decodeIfPresent(String.self, forKey: .senderName).flatMap { $0.isEmpty ? nil : $0 }
        isGroup = try values.decodeIfPresent(Bool.self, forKey: .isGroup) ?? false
        fromMe = try values.decodeIfPresent(Bool.self, forKey: .fromMe) ?? false
        mentionsMe = try values.decodeIfPresent(Bool.self, forKey: .mentionsMe) ?? false
        repliesToMe = try values.decodeIfPresent(Bool.self, forKey: .repliesToMe) ?? false
        kind = try values.decode(Kind.self, forKey: .kind)
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        time = Date(timeIntervalSince1970: try values.decode(Double.self, forKey: .time))
        muted = try values.decodeIfPresent(Bool.self, forKey: .muted) ?? false
    }

    private enum Keys: String, CodingKey {
        case id, chat, chatName, chatLid, sender, senderName, isGroup, fromMe, mentionsMe, repliesToMe, kind, text, time, muted
    }
}

// Someone or a group the user can message: people by the name on their phone, groups by their subject.
public struct WhatsAppContact: Equatable, Sendable, Decodable {
    public var chat: String
    public var name: String
    public var number: String?
    public var isGroup: Bool

    public init(chat: String, name: String, number: String? = nil, isGroup: Bool = false) {
        self.chat = chat
        self.name = name
        self.number = number
        self.isGroup = isGroup
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        chat = try values.decode(String.self, forKey: .chat)
        name = try values.decode(String.self, forKey: .name)
        number = try values.decodeIfPresent(String.self, forKey: .number)
        isGroup = try values.decodeIfPresent(Bool.self, forKey: .isGroup) ?? false
    }

    private enum Keys: String, CodingKey {
        case chat, name, number, isGroup
    }
}

// What Case tells the helper, one JSON line each.
public enum WhatsAppCommand: Equatable, Sendable {
    case link
    case cancel
    case logout
    case send(id: String, chat: String, text: String)
    case contacts(id: String)

    public var line: String {
        var fields: [String: String]
        switch self {
        case .link: fields = ["cmd": "link"]
        case .cancel: fields = ["cmd": "cancel"]
        case .logout: fields = ["cmd": "logout"]
        case .send(let id, let chat, let text): fields = ["cmd": "send", "id": id, "chat": chat, "text": text]
        case .contacts(let id): fields = ["cmd": "contacts", "id": id]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(fields)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

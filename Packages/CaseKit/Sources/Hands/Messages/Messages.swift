import AppKit

/// iMessage and SMS: reading from Messages' database, sending through the Messages app.
public enum Messages {
    public struct Message: Sendable, Equatable {
        public var date: Date
        /// "You", a contact's name, or their number when they aren't in Contacts.
        public var sender: String
        public var text: String
    }

    public struct Conversation: Sendable, Equatable {
        public var name: String
        public var last: Message
    }

    public struct Recipient: Sendable, Equatable {
        public var name: String
        public var address: String
        /// "iMessage" or "SMS", from how this address was last messaged.
        public var service: String
    }

    public enum Lookup: Sendable, Equatable {
        case found(Recipient)
        /// Several people or numbers match; the user should pick one.
        case several([Recipient])
        case nobody
    }

    public enum Failure: LocalizedError {
        case noFullDiskAccess
        case nobody(String)
        case notSent(String)

        public var errorDescription: String? {
            switch self {
            case .noFullDiskAccess: "Case needs Full Disk Access to read Messages."
            case .nobody(let who): "No conversation with \(who) was found in Messages."
            case .notSent(let who): "Messages couldn't send it to \(who). It may need a different number or service."
            }
        }
    }

    public static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    private static let longestMessage = 600

    // MARK: Reading

    /// The latest conversations, newest first, each with its last message.
    @concurrent
    public static func recent(_ limit: Int) async throws -> [Conversation] {
        let database = try MessagesDatabase()
        let people = await People.load()
        var conversations: [Conversation] = []
        try database.query("""
            SELECT c.display_name, c.chat_identifier, m.text, m.attributedBody, m.is_from_me, m.date, m.cache_has_attachments, h.id
            FROM chat c
            JOIN message m ON m.ROWID = (
                SELECT cmj.message_id FROM chat_message_join cmj JOIN message x ON x.ROWID = cmj.message_id
                WHERE cmj.chat_id = c.ROWID AND x.associated_message_type = 0 AND x.item_type = 0
                ORDER BY x.date DESC LIMIT 1)
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            ORDER BY m.date DESC LIMIT ?
            """, [Int64(limit)]) { row in
            let identifier = row.text(1) ?? ""
            let name = row.text(0).flatMap { $0.isEmpty ? nil : $0 } ?? people?.name(for: identifier) ?? identifier
            conversations.append(Conversation(name: name, last: message(row, from: 2, people: people)))
        }
        return conversations
    }

    /// The last messages with one person, oldest first.
    @concurrent
    public static func conversation(with who: String, count: Int) async throws -> (name: String, messages: [Message]) {
        let database = try MessagesDatabase()
        let people = await People.load()
        let wanted = Set(addresses(for: who, people: people).map(People.key))
        var handles: [Int64] = []
        try database.query("SELECT ROWID, id FROM handle") { row in
            if wanted.contains(People.key(row.text(1) ?? "")) { handles.append(row.int(0)) }
        }
        guard !handles.isEmpty else { throw Failure.nobody(who) }

        let list = handles.map(String.init).joined(separator: ",")
        var messages: [Message] = []
        // Their one-to-one chats; group chats they're in stay out unless asked for by name.
        try database.query("""
            SELECT m.text, m.attributedBody, m.is_from_me, m.date, m.cache_has_attachments, h.id
            FROM message m
            JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE cmj.chat_id IN (
                SELECT chat_id FROM chat_handle_join GROUP BY chat_id
                HAVING COUNT(*) = 1 AND MAX(handle_id) IN (\(list)))
              AND m.associated_message_type = 0 AND m.item_type = 0
            ORDER BY m.date DESC LIMIT ?
            """, [Int64(count)]) { row in
            messages.append(message(row, from: 0, people: people))
        }
        let name = people?.matching(who).first?.name ?? people?.name(for: who) ?? who
        return (name, messages.reversed())
    }

    /// Whether they've sent anything since `date`, in a one-to-one chat. Nil when Messages can't be read.
    public static func hasReplied(_ address: String, since date: Date) async -> Bool? {
        do {
            return try await conversation(with: address, count: 30).messages.contains { $0.sender != "You" && $0.date > date }
        } catch Failure.nobody {
            return false
        } catch {
            return nil
        }
    }

    /// Columns from `start`: text, attributedBody, is_from_me, date, cache_has_attachments, handle id.
    private static func message(_ row: MessagesDatabase.Row, from start: Int32, people: People?) -> Message {
        let body = (words(row, from: start) ?? (row.int(start + 4) != 0 ? "[a photo or file]" : "")).replacing("\u{FFFC}", with: "")
        let address = row.text(start + 5) ?? ""
        return Message(
            date: date(fromStored: row.int(start + 3)),
            sender: row.int(start + 2) != 0 ? "You" : people?.name(for: address) ?? address,
            text: body.count > longestMessage ? body.prefix(longestMessage) + "…" : body
        )
    }

    /// Columns from `start`: text, attributedBody. Newer messages keep their words only in the archived body.
    private static func words(_ row: MessagesDatabase.Row, from start: Int32) -> String? {
        row.text(start).flatMap { $0.isEmpty ? nil : $0 } ?? row.data(start + 1).flatMap(MessageText.plain)
    }

    /// Nanoseconds since 2001 in newer databases, seconds in older ones.
    static func date(fromStored value: Int64) -> Date {
        Date(timeIntervalSinceReferenceDate: value > 10_000_000_000 ? Double(value) / 1_000_000_000 : Double(value))
    }

    // MARK: Sending

    @concurrent
    public static func recipient(for who: String) async -> Lookup {
        let people = await People.load()
        let lastService = (try? servicesByAddress()) ?? [:]
        let service = { (address: String) in lastService[People.key(address)] ?? "iMessage" }

        if People.isAddress(who) {
            return .found(Recipient(name: people?.name(for: who) ?? who, address: who, service: service(who)))
        }
        let matches = people?.matching(who) ?? []
        guard let person = matches.first else { return .nobody }
        guard matches.count == 1 else {
            return .several(matches.prefix(5).map { Recipient(name: $0.name, address: $0.addresses[0], service: service($0.addresses[0])) })
        }
        // A number they've messaged before wins; otherwise one number is clear, several need a choice.
        let used = person.addresses.filter { lastService[People.key($0)] != nil }
        let choices = used.isEmpty ? person.addresses : used
        let recipients = choices.map { Recipient(name: person.name, address: $0, service: service($0)) }
        return recipients.count == 1 ? .found(recipients[0]) : .several(recipients)
    }

    public static func send(_ text: String, to recipient: Recipient) async throws {
        let account = recipient.service == "iMessage" ? "iMessage" : "SMS"
        _ = try await AppleScript.run("""
            on run argv
                tell application "Messages"
                    set theAccount to 1st account whose service type = \(account)
                    send (item 1 of argv) to participant (item 2 of argv) of theAccount
                end tell
            end run
            """, language: .appleScript, app: "Messages", [text, recipient.address])
        if try await failedToSend(text, to: recipient.address) { throw Failure.notSent(recipient.name) }
    }

    /// Messages takes a message even when it can't deliver it, so look for an error on it. Without Full
    /// Disk Access there's nothing to check.
    @concurrent
    private static func failedToSend(_ text: String, to address: String) async throws -> Bool {
        try? await Task.sleep(for: .seconds(2))
        guard let database = try? MessagesDatabase() else { return false }
        var failed = false
        try database.query("""
            SELECT m.error, h.id, m.text, m.attributedBody FROM message m LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE m.is_from_me = 1 ORDER BY m.date DESC LIMIT 5
            """) { row in
            if People.key(row.text(1) ?? "") == People.key(address), words(row, from: 2) == text, row.int(0) != 0 { failed = true }
        }
        return failed
    }

    /// How each address was last messaged, so a reply goes the same way.
    private static func servicesByAddress() throws -> [String: String] {
        var services: [String: String] = [:]
        try MessagesDatabase().query("SELECT id, service FROM handle ORDER BY ROWID") { row in
            if let id = row.text(0), let service = row.text(1) { services[People.key(id)] = service }
        }
        return services
    }

    private static func addresses(for who: String, people: People?) -> [String] {
        People.isAddress(who) ? [who] : (people?.matching(who) ?? []).flatMap(\.addresses)
    }
}

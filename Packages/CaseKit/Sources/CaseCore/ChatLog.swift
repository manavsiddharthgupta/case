import Foundation

public enum ChatLog {
    public struct Chat: Identifiable, Equatable, Sendable {
        public var id: String
        public var turns: [Turn]

        public init(id: String, turns: [Turn]) {
            self.id = id
            self.turns = turns
        }

        public var started: Date { turns.first?.asked ?? .distantPast }
        public var updated: Date { turns.last?.ended ?? turns.last?.asked ?? .distantPast }
        public var title: String { ChatLog.title(turns.first?.question ?? "") }
    }

    public struct Used: Equatable, Sendable {
        public enum Kind: String, Sendable {
            case person, note
        }

        public var kind: Kind
        public var title: String
        public var text: String

        public init(kind: Kind, title: String, text: String) {
            self.kind = kind
            self.title = title
            self.text = text
        }

        public var json: JSON { ["kind": .string(kind.rawValue), "title": .string(title), "text": .string(text)] }

        init?(_ json: JSON) {
            guard let kind = json["kind"]?.string.flatMap(Kind.init), let title = json["title"]?.string else { return nil }
            self.init(kind: kind, title: title, text: json["text"]?.string ?? "")
        }
    }

    // An approval Case asked for while answering, and what the user said; after is how much of the answer came before it.
    public struct Approval: Equatable, Sendable {
        public var confirmation: Confirmation
        public var allowed: Bool
        public var after: Int

        public init(_ confirmation: Confirmation, allowed: Bool, after: Int) {
            self.confirmation = confirmation
            self.allowed = allowed
            self.after = after
        }

        public var json: [String: JSON] {
            var json: [String: JSON] = ["title": .string(confirmation.title), "allowed": .bool(allowed), "after": .number(Double(after))]
            if let detail = confirmation.detail { json["detail"] = .string(detail) }
            return json
        }

        init?(_ entry: [String: JSON]) {
            guard let title = entry["title"]?.string, let allowed = entry["allowed"]?.bool else { return nil }
            self.init(Confirmation(title: title, detail: entry["detail"]?.string), allowed: allowed,
                      after: max(Int(entry["after"]?.number ?? 0), 0))
        }
    }

    public struct Turn: Identifiable, Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            case unfinished
            case done
            case stopped
            case failed(String)
        }

        public var id: String
        public var question: String
        public var source: String?
        public var asked: Date
        public var answer = ""
        public var steps: [String] = []
        public var tools: [ToolCall] = []
        public var used: [Used] = []
        public var approvals: [Approval] = []
        public var status = Status.unfinished
        public var ended: Date?

        public init(id: String, question: String, source: String? = nil, asked: Date, answer: String = "", steps: [String] = [],
                    tools: [ToolCall] = [], status: Status = .unfinished, ended: Date? = nil) {
            self.id = id
            self.question = question
            self.source = source
            self.asked = asked
            self.answer = answer
            self.steps = steps
            self.tools = tools
            self.status = status
            self.ended = ended
        }
    }

    public struct ToolCall: Equatable, Sendable {
        public var name: String
        public var input: JSON
        public var reply: String
        public var failed: Bool

        public init(name: String, input: JSON, reply: String, failed: Bool) {
            self.name = name
            self.input = input
            self.reply = reply
            self.failed = failed
        }
    }

    static let gap: TimeInterval = 20 * 60

    public static func load(files: [URL] = ActivityLog.files()) -> [Chat] {
        chats(in: ActivityLog.entries(in: files))
    }

    public static func chats(in entries: [[String: JSON]]) -> [Chat] {
        var chats: [String: Chat] = [:]
        var order: [String] = []
        var legacyChat: String?
        var legacyTurn: String?
        var legacyLast: Date?

        for entry in entries {
            guard let event = entry["event"]?.string, ["asked", "answered", "stopped", "failed", "tool", "looked up", "approval"].contains(event),
                  let at = entry["at"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }) else { continue }
            var chatID = entry["chat"]?.string
            var turnID = entry["turn"]?.string
            if chatID != nil {
                legacyChat = nil
                legacyTurn = nil
            } else {
                let isNear = legacyLast.map { at.timeIntervalSince($0) < gap } ?? false
                if event == "asked" {
                    if legacyChat == nil || !isNear { legacyChat = "log-" + at.ISO8601Format() }
                    legacyTurn = "log-turn-\(at.timeIntervalSince1970)"
                } else if !isNear {
                    continue
                }
                guard legacyChat != nil else { continue }
                chatID = legacyChat
                turnID = legacyTurn
                legacyLast = at
            }
            guard let chatID, let turnID else { continue }

            if event == "asked" {
                let turn = Turn(id: turnID, question: entry["question"]?.string ?? "", source: entry["source"]?.string, asked: at)
                if chats[chatID] == nil {
                    chats[chatID] = Chat(id: chatID, turns: [])
                    order.append(chatID)
                }
                chats[chatID]?.turns.append(turn)
                continue
            }
            guard let index = chats[chatID]?.turns.lastIndex(where: { $0.id == turnID }) else { continue }
            switch event {
            case "looked up":
                chats[chatID]?.turns[index].used = entry["used"]?.array?.compactMap(Used.init) ?? []
            case "approval":
                if let approval = Approval(entry) { chats[chatID]?.turns[index].approvals.append(approval) }
            case "tool":
                chats[chatID]?.turns[index].tools.append(ToolCall(name: entry["name"]?.string ?? "", input: entry["input"] ?? .null,
                                                                  reply: entry["reply"]?.string ?? "", failed: entry["failed"]?.bool ?? false))
            default:
                chats[chatID]?.turns[index].answer = entry["answer"]?.string ?? ""
                chats[chatID]?.turns[index].steps = entry["steps"]?.array?.compactMap(\.string) ?? []
                chats[chatID]?.turns[index].ended = at
                chats[chatID]?.turns[index].status = switch event {
                case "answered": .done
                case "stopped": .stopped
                default: .failed(entry["error"]?.string ?? "Claude couldn't finish that.")
                }
            }
        }
        return order.compactMap { chats[$0] }.filter { !$0.turns.isEmpty }.sorted { $0.updated > $1.updated }
    }

    public static func learned(in entries: [[String: JSON]]) -> [String: Date] {
        entries.reduce(into: [:]) { learned, entry in
            guard entry["event"]?.string == "learned", let chat = entry["chat"]?.string,
                  let upTo = entry["up to"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }) else { return }
            learned[chat] = max(learned[chat] ?? .distantPast, upTo)
        }
    }

    public static func toLearn(_ chats: [Chat], learned: [String: Date], now: Date, besides current: String?,
                               within: TimeInterval = 3 * 86400, quietFor: TimeInterval = 60) -> [Chat] {
        chats.compactMap { chat in
            guard chat.id != current, chat.updated > now - within, chat.updated < now - quietFor else { return nil }
            var chat = chat
            if let upTo = learned[chat.id] { chat.turns = chat.turns.filter { $0.asked > upTo } }
            return chat.turns.isEmpty ? nil : chat
        }
        .sorted { $0.updated < $1.updated }
    }

    public static func delete(_ chat: Chat, files: [URL] = ActivityLog.files()) throws {
        let turns = Set(chat.turns.map(\.id))
        let legacyTimes = chat.turns.first.map { first in first.asked ... (chat.updated) }
        try ActivityLog.remove(in: files) { entry in
            guard let event = entry["event"]?.string, ["asked", "answered", "stopped", "failed", "tool", "looked up", "approval", "chat ended", "learned"].contains(event) else {
                return false
            }
            if let id = entry["chat"]?.string { return id == chat.id || entry["turn"]?.string.map(turns.contains) == true }
            guard chat.id.hasPrefix("log-"), let legacyTimes,
                  let at = entry["at"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }) else { return false }
            return legacyTimes.contains(at)
        }
    }

    public static func context(of chat: Chat, limit: Int = 16_000) -> String? {
        var kept: [String] = []
        var size = 0
        for turn in chat.turns.reversed() {
            let answer = turn.answer.isEmpty ? "(no answer)" : turn.answer
            let text = "User: \(turn.question)\nYou: \(answer)"
            guard size + text.count <= limit || kept.isEmpty else { break }
            kept.insert(String(text.prefix(limit)), at: 0)
            size += text.count
        }
        guard !kept.isEmpty else { return nil }
        return "This continues an earlier chat with the user. What was said so far:\n\n" + kept.joined(separator: "\n\n")
            + "\n\nCarry on from there. Their next message follows."
    }

    public static func title(_ question: String) -> String {
        let flat = question.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard flat.count > 48 else { return flat }
        let cut = flat.prefix(48)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return word.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }
}


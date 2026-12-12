import Foundation

public enum ChatLog {
    public struct Chat: Identifiable, Equatable, Sendable, Codable {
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

    public struct Used: Equatable, Sendable, Codable {
        public enum Kind: String, Sendable, Codable {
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

    // A question and Case's answer to it, as its parts in the order they happened.
    public struct Turn: Identifiable, Equatable, Sendable, Codable {
        public enum Status: Equatable, Sendable, Codable {
            case unfinished
            case done
            case stopped
            case failed(String)
        }

        public var id: String
        public var question: String
        public var source: String?
        public var asked: Date
        public var repliesTo: QuotedMessage?
        public var parts: [AnswerPart]
        public var used: [Used]
        public var status: Status
        public var ended: Date?

        public init(id: String, question: String, source: String? = nil, asked: Date, repliesTo: QuotedMessage? = nil, parts: [AnswerPart] = [],
                    used: [Used] = [], status: Status = .unfinished, ended: Date? = nil) {
            self.id = id
            self.question = question
            self.source = source
            self.asked = asked
            self.repliesTo = repliesTo
            self.parts = parts
            self.used = used
            self.status = status
            self.ended = ended
        }

        public init(id: String, question: String, source: String? = nil, asked: Date, answer: String, status: Status = .unfinished,
                    ended: Date? = nil) {
            self.init(id: id, question: question, source: source, asked: asked, parts: answer.isEmpty ? [] : [.text(answer)], status: status,
                      ended: ended)
        }

        // Case's words, without its steps.
        public var answer: String { parts.text }
        public var steps: [Step] { parts.steps }
    }

    static let gap: TimeInterval = 20 * 60

    // Chats as the activity diary kept them, from before chats had their own files. Read once, to bring them over.
    public static func fromDiary(files: [URL] = ActivityLog.files()) -> [Chat] {
        chats(in: ActivityLog.entries(in: files))
    }

    public static func chats(in entries: [[String: JSON]]) -> [Chat] {
        var chats: [String: Chat] = [:]
        var answers: [String: DiaryAnswer] = [:]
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
            let key = chatID + " " + turnID

            if event == "asked" {
                let turn = Turn(id: turnID, question: entry["question"]?.string ?? "", source: entry["source"]?.string, asked: at)
                if chats[chatID] == nil {
                    chats[chatID] = Chat(id: chatID, turns: [])
                    order.append(chatID)
                }
                chats[chatID]?.turns.append(turn)
                answers[key] = DiaryAnswer()
                continue
            }
            guard let index = chats[chatID]?.turns.lastIndex(where: { $0.id == turnID }) else { continue }
            switch event {
            case "looked up":
                chats[chatID]?.turns[index].used = entry["used"]?.array?.compactMap(Used.init) ?? []
            case "approval":
                if let title = entry["title"]?.string, let allowed = entry["allowed"]?.bool {
                    answers[key]?.approvals.append((Confirmation(title: title, detail: entry["detail"]?.string), allowed,
                                                    max(Int(entry["after"]?.number ?? 0), 0)))
                }
            case "tool":
                answers[key]?.tools.append((entry["name"]?.string ?? "", entry["input"] ?? .object([:]), entry["failed"]?.bool ?? false))
            default:
                answers[key]?.text = entry["answer"]?.string ?? ""
                answers[key]?.labels = entry["steps"]?.array?.compactMap(\.string) ?? []
                chats[chatID]?.turns[index].ended = at
                chats[chatID]?.turns[index].status = switch event {
                case "answered": .done
                case "stopped": .stopped
                default: .failed(entry["error"]?.string ?? "Claude couldn't finish that.")
                }
            }
            chats[chatID]?.turns[index].parts = answers[key]?.parts(turn: turnID) ?? []
        }
        return order.compactMap { chats[$0] }.filter { !$0.turns.isEmpty }.sorted { $0.updated > $1.updated }
    }

    // What the diary kept of an answer: its whole text, its tools apart from it, and approvals placed by how much text
    // came before them. Turned into parts, the tools come first and each approval sits where it was asked.
    private struct DiaryAnswer {
        var text = ""
        var labels: [String] = []
        var tools: [(name: String, input: JSON, failed: Bool)] = []
        var approvals: [(confirmation: Confirmation, allowed: Bool, after: Int)] = []

        func parts(turn: String) -> [AnswerPart] {
            var parts: [AnswerPart] = tools.enumerated().map { index, tool in
                .step(Step(id: "\(turn)-tool-\(index)", name: tool.name, label: labels.count == tools.count ? labels[index] : tool.name,
                           input: tool.input, state: tool.failed ? .failed : .done))
            }
            var start = 0
            for (index, approval) in approvals.sorted(by: { $0.after < $1.after }).enumerated() {
                let end = min(max(approval.after, start), text.count)
                if end > start { parts.append(.text(String(text.dropFirst(start).prefix(end - start)))) }
                parts.append(.step(Step(id: "\(turn)-approval-\(index)", name: "approval", label: approval.confirmation.title,
                                        state: approval.allowed ? .done : .failed,
                                        approval: .init(approval.confirmation, decision: approval.allowed ? .allowed : .cancelled))))
                start = end
            }
            if text.count > start { parts.append(.text(String(text.dropFirst(start)))) }
            return parts
        }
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


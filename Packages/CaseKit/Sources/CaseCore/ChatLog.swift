import Foundation

/// The chats in the activity log, for the window's Recent list and for continuing one. Entries with a chat id
/// group by it; older ones, from before chats had ids, group by time: a quiet gap of 20 minutes or more starts a
/// new chat, which is when Case forgets a conversation.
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
        /// The first question, cut at a word to fit a sidebar row.
        public var title: String { ChatLog.title(turns.first?.question ?? "") }
    }

    public struct Turn: Identifiable, Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            /// No answer was kept: Case was quit or Claude stopped while answering.
            case unfinished
            case done
            case stopped
            case failed(String)
        }

        public var id: String
        public var question: String
        /// "notch" or "window", and whether it was typed or spoken; nil in entries from before that was kept.
        public var source: String?
        public var asked: Date
        public var answer = ""
        public var steps: [String] = []
        public var tools: [ToolCall] = []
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
    }

    /// The quiet gap that starts a new chat among entries without a chat id.
    static let gap: TimeInterval = 20 * 60

    /// Every chat in the log, the one used last first.
    public static func load(files: [URL] = ActivityLog.files()) -> [Chat] {
        chats(in: ActivityLog.entries(in: files))
    }

    /// Chats from log entries, oldest entry first. Entries that aren't part of a chat are left out.
    public static func chats(in entries: [[String: JSON]]) -> [Chat] {
        var chats: [String: Chat] = [:]
        var order: [String] = []
        /// Where an entry without ids goes: the chat and turn of the last question without ids.
        var legacyChat: String?
        var legacyTurn: String?
        var legacyLast: Date?

        for entry in entries {
            guard let event = entry["event"]?.string, ["asked", "answered", "stopped", "failed", "tool"].contains(event),
                  let at = entry["at"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }) else { continue }
            var chatID = entry["chat"]?.string
            var turnID = entry["turn"]?.string
            if chatID != nil {
                // Chats have ids from here on: nothing after this belongs to an old one.
                legacyChat = nil
                legacyTurn = nil
            } else {
                // Only an entry soon after an old question is part of it. A tool call outside any chat, like
                // onboarding's or the evening summary's, isn't.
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

    /// Takes a chat out of the log for good: its questions, tool calls and answers.
    public static func delete(_ chat: Chat, files: [URL] = ActivityLog.files()) throws {
        let turns = Set(chat.turns.map(\.id))
        let legacyTimes = chat.turns.first.map { first in first.asked ... (chat.updated) }
        try ActivityLog.remove(in: files) { entry in
            guard let event = entry["event"]?.string, ["asked", "answered", "stopped", "failed", "tool", "chat ended"].contains(event) else {
                return false
            }
            if let id = entry["chat"]?.string { return id == chat.id || entry["turn"]?.string.map(turns.contains) == true }
            // An entry from before chats had ids: it's this chat's when it falls in its time.
            guard chat.id.hasPrefix("log-"), let legacyTimes,
                  let at = entry["at"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }) else { return false }
            return legacyTimes.contains(at)
        }
    }

    /// What a fresh Claude is told before the next question of a chat it doesn't remember: the questions and
    /// answers so far, newest kept when there's more than fits.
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

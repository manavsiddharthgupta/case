import Brain
import Foundation

/// Changing what Case knows about the user by telling it, like "Saurabh is a colleague, not a friend": Claude
/// rewrites the list with the change made and every other line left as it was. It has no tools, so a request can't
/// reach anything but the list.
public enum AboutYouChange {
    public enum Failure: LocalizedError, Equatable {
        case nothingAsked
        case noList
        case tooMuchGone

        public var errorDescription: String? {
            switch self {
            case .nothingAsked: "Say what to change."
            case .noList: "Case couldn't make sense of that. Try saying it another way."
            case .tooMuchGone: "That would have removed most of what Case knows, so nothing was changed. Say which part to remove."
            }
        }
    }

    /// The list, changed. `ask` is Claude, given the request and its instructions.
    public static func apply(_ request: String, to lines: [String],
                             ask: (String, String) async throws -> String = { try await ClaudeCLI.complete($0, instructions: $1) })
        async throws -> [String] {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { throw Failure.nothingAsked }
        let list = lines.isEmpty ? "(nothing yet)" : lines.map { "- " + $0 }.joined(separator: "\n")
        let reply = try await ask("The list now:\n\(list)\n\nWhat the user wants changed:\n\(request)", instructions)
        let changed = parse(reply)
        guard !changed.isEmpty || isAskingToClear(request) else { throw Failure.noList }
        // A slip that drops most of the list is caught, unless the user asked for that.
        if lines.count >= 4, changed.count < lines.count / 2, !isAskingToRemove(request) { throw Failure.tooMuchGone }
        return changed
    }

    /// The list from Claude's reply: its "- " lines, without a code fence or anything said around them.
    static func parse(_ reply: String) -> [String] {
        let lines = reply.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let listed = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") || $0.hasPrefix("• ") }
        let kept = listed.isEmpty ? lines.filter { !$0.hasPrefix("```") && !$0.isEmpty } : listed
        return kept.map { $0.replacing(/^[-*•]\s+/, with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "(nothing yet)" }
    }

    static func isAskingToRemove(_ request: String) -> Bool {
        request.lowercased().firstMatch(of: /\b(remove|delete|forget|drop|clear|erase|hata|hatao|mita)\b/) != nil
    }

    static func isAskingToClear(_ request: String) -> Bool {
        isAskingToRemove(request) && request.lowercased().firstMatch(of: /\b(all|everything|sab|whole)\b/) != nil
    }

    /// Lines that weren't there before, to show what changed.
    public static func newLines(_ after: [String], comparedWith before: [String]) -> Set<String> {
        Set(after).subtracting(before)
    }

    static let instructions = """
        You keep a short list of facts about the user, which their assistant, Case, reads before every chat. \
        The user tells you what to change. Make that change and nothing else.

        - Reply with the whole list and nothing more: one fact per line, each starting with "- ".
        - Keep every other line exactly as it is, word for word, in the same order.
        - Change a line in place when the request corrects it; add a new line at the end when it's new.
        - Remove a line only when the user asks to remove or forget it.
        - Keep each line short, in the list's style, like "People: Devansh (friend), Saurabh (colleague)".
        - The user may write in Hindi, English or both; write the list in English.
        - Never add a password, PIN or card number to the list.
        - If the request isn't about the user, or isn't clear, reply with the list unchanged.
        """
}

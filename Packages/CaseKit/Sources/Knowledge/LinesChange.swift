import Brain
import Foundation

public enum LinesChange {
    public enum Failure: LocalizedError, Equatable {
        case nothingAsked
        case noList
        case tooMuchGone

        public var errorDescription: String? {
            switch self {
            case .nothingAsked: "Say what to change."
            case .noList: "Case couldn't make sense of that. Try saying it another way."
            case .tooMuchGone: "That would have removed most of this memory, so nothing was changed. Say which part to remove."
            }
        }
    }

    public static func apply(_ request: String, to lines: [String], about subject: String = "the user",
                             ask: (String, String) async throws -> String = ClaudeCLI.completeCarefully)
        async throws -> [String] {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { throw Failure.nothingAsked }
        let list = lines.isEmpty ? "(nothing yet)" : lines.map { "- " + $0 }.joined(separator: "\n")
        let reply = try await ask("The list now:\n\(list)\n\nWhat the user wants changed:\n\(request)", instructions(about: subject))
        let changed = parse(reply)
        guard !changed.isEmpty || isAskingToClear(request) else { throw Failure.noList }
        if lines.count >= 4, changed.count < lines.count / 2, !isAskingToRemove(request) { throw Failure.tooMuchGone }
        return changed
    }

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

    public static func rebased(_ changed: [String], from before: [String], onto current: [String]) -> [String] {
        changed + current.filter { !before.contains($0) && !changed.contains($0) }
    }

    static func instructions(about subject: String) -> String {
        """
        You keep a short list of facts about \(subject), which their assistant, Case, reads before every chat. \
        The user tells you what to change. Make that change and nothing else.

        - Reply with the whole list and nothing more, each line starting with "- ".
        - Keep every other line exactly as it is, word for word, in the same order.
        - Keep the list as short as it can be. Change a line in place when the request corrects or adds to it; add a new \
        line only for something new that fits no line there.
        - Keep related facts on one line, all of one kind of thing together, like "Profiles: A for work, B for home, \
        C for shopping" rather than a line per profile. Don't repeat the same words on every line.
        - Remove a line only when the user asks to remove or forget it.
        - Write only what the user said; never add a detail they didn't say.
        - The user may write in Hindi, English or both; write the list in English.
        - Never add a password, PIN or card number to the list.
        - If the request isn't about \(subject), or isn't clear, reply with the list unchanged.
        """
    }
}

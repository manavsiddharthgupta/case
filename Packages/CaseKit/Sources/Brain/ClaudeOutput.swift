import CaseCore
import Foundation

/// Reads the lines `claude --output-format stream-json` prints and keeps only what Case shows.
struct ClaudeOutput {
    enum Item: Equatable {
        case started(model: String, servers: [String: String])
        case event(AgentEvent)
        case finished(error: String?)
    }

    private var turnHasText = false
    /// A message has started since the last text. Its paragraph break waits for its text: most messages after a
    /// tool step are only another tool call, and a break for each would leave rows of empty lines.
    private var breakPending = false
    /// How many line breaks the text so far ends with, so a paragraph break never stacks on Claude's own.
    private var endingBreaks = 0

    mutating func read(_ line: Data) -> [Item] {
        guard let json = try? JSON(data: line) else { return [] }
        switch json["type"]?.string {
        case "system" where json["subtype"]?.string == "init":
            var servers: [String: String] = [:]
            for server in json["mcp_servers"]?.array ?? [] {
                if let name = server["name"]?.string { servers[name] = server["status"]?.string ?? "" }
            }
            return [.started(model: json["model"]?.string ?? "", servers: servers)]

        case "stream_event":
            return streamEvent(json["event"] ?? .null)

        case "assistant":
            // Tool calls are taken from the finished message, where their input is complete.
            let blocks = json["message"]?["content"]?.array ?? []
            return blocks.compactMap { block in
                guard block["type"]?.string == "tool_use", let name = block["name"]?.string else { return nil }
                return .event(.tool(name: Self.shortName(name), input: block["input"] ?? [:]))
            }

        case "result":
            turnHasText = false
            breakPending = false
            endingBreaks = 0
            let isError = json["is_error"]?.bool ?? false
            return [.finished(error: isError ? (json["result"]?.string ?? json["subtype"]?.string ?? "") : nil)]

        default:
            return []
        }
    }

    private mutating func streamEvent(_ event: JSON) -> [Item] {
        switch event["type"]?.string {
        case "message_start" where turnHasText:
            // A new message after a tool step starts a new paragraph instead of running on, once it has text.
            breakPending = true
            return []
        case "content_block_delta":
            guard event["delta"]?["type"]?.string == "text_delta", var text = event["delta"]?["text"]?.string else { return [] }
            var items: [Item] = []
            if breakPending {
                // The new paragraph starts at its first word, one empty line after the last, however Claude spaced it.
                text = String(text.drop(while: \.isNewline))
                guard !text.isEmpty else { return [] }
                breakPending = false
                if endingBreaks < 2 { items.append(.event(.text(String(repeating: "\n", count: 2 - endingBreaks)))) }
            }
            guard !text.isEmpty else { return [] }
            turnHasText = true
            let breaks = text.reversed().prefix(while: \.isNewline).count
            endingBreaks = breaks == text.count ? endingBreaks + breaks : breaks
            return items + [.event(.text(text))]
        default:
            return []
        }
    }

    static func shortName(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.split(separator: "__", maxSplits: 2).last.map(String.init) ?? name
    }
}

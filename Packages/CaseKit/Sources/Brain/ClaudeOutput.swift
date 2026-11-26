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
            let isError = json["is_error"]?.bool ?? false
            return [.finished(error: isError ? (json["result"]?.string ?? json["subtype"]?.string ?? "") : nil)]

        default:
            return []
        }
    }

    private mutating func streamEvent(_ event: JSON) -> [Item] {
        switch event["type"]?.string {
        case "message_start" where turnHasText:
            // A new message after a tool step starts a new paragraph instead of running on.
            return [.event(.text("\n\n"))]
        case "content_block_delta":
            guard event["delta"]?["type"]?.string == "text_delta", let text = event["delta"]?["text"]?.string else { return [] }
            turnHasText = true
            return [.event(.text(text))]
        default:
            return []
        }
    }

    static func shortName(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.split(separator: "__", maxSplits: 2).last.map(String.init) ?? name
    }
}

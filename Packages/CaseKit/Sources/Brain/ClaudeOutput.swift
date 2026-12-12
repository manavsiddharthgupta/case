import CaseCore
import Foundation

struct ClaudeOutput {
    enum Item: Equatable {
        case started(model: String, servers: [String: String])
        case event(AgentEvent)
        case finished(error: String?)
    }

    private var toolNames: [String: String] = [:]
    private var turnHasText = false
    private var breakPending = false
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

        // Only Case's own words stream into the answer; a helper's words go to Case, not to the user.
        case "stream_event" where json["parent_tool_use_id"]?.string == nil:
            return streamEvent(json["event"] ?? .null)

        case "assistant":
            let blocks = json["message"]?["content"]?.array ?? []
            return blocks.compactMap { block in
                guard block["type"]?.string == "tool_use", let id = block["id"]?.string, let name = block["name"]?.string else { return nil }
                toolNames[id] = Self.shortName(name)
                return .event(.tool(id: id, name: Self.shortName(name), input: block["input"] ?? [:], parent: json["parent_tool_use_id"]?.string))
            }

        case "user":
            let blocks = json["message"]?["content"]?.array ?? []
            return blocks.compactMap { block in
                guard block["type"]?.string == "tool_result", let id = block["tool_use_id"]?.string else { return nil }
                let failed = block["is_error"]?.bool ?? false
                let sites = toolNames.removeValue(forKey: id) == "WebSearch" && !failed ? Self.sites(in: block["content"] ?? .null) : []
                return .event(.toolFinished(id: id, failed: failed, sites: sites))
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
            breakPending = true
            return []
        case "content_block_delta":
            guard event["delta"]?["type"]?.string == "text_delta", var text = event["delta"]?["text"]?.string else { return [] }
            var items: [Item] = []
            if breakPending {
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

    // The sites a web search's results link to, by name, without "www.", each once, at most six.
    static func sites(in content: JSON) -> [String] {
        let text = switch content {
        case .string(let text): text
        case .array(let blocks): blocks.compactMap { $0["text"]?.string }.joined(separator: "\n")
        default: ""
        }
        var seen: [String] = []
        for match in text.matches(of: /https?:\/\/([A-Za-z0-9.-]+)/) {
            var host = String(match.output.1).lowercased()
            if host.hasPrefix("www.") { host.removeFirst(4) }
            if !host.isEmpty, !seen.contains(host) { seen.append(host) }
            if seen.count == 6 { break }
        }
        return seen
    }

    static func shortName(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.split(separator: "__", maxSplits: 2).last.map(String.init) ?? name
    }
}

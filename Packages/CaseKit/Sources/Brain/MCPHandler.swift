import CaseCore
import Foundation

struct MCPHandler: Sendable {
    let tools: [Tool]

    func reply(to body: Data) async -> JSON? {
        guard let message = try? JSON(data: body), let method = message["method"]?.string else {
            return Self.error(id: .null, code: -32700, "Parse error")
        }
        guard let id = message["id"] else { return nil }
        let params = message["params"] ?? [:]

        switch method {
        case "initialize":
            return Self.result(id: id, [
                "protocolVersion": params["protocolVersion"] ?? "2025-06-18",
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "case", "version": "1"],
            ])
        case "ping":
            return Self.result(id: id, [:])
        case "tools/list":
            let list = tools.map { JSON.object(["name": .string($0.name), "description": .string($0.description), "inputSchema": $0.schema]) }
            return Self.result(id: id, ["tools": .array(list)])
        case "tools/call":
            guard let name = params["name"]?.string, let tool = tools.first(where: { $0.name == name }) else {
                return Self.error(id: id, code: -32602, "Unknown tool")
            }
            // Claude Code says which of its tool calls this is, so an approval or outcome can land on that step.
            let step = params["_meta"]?["claudecode/toolUseId"]?.string
            let result = await ToolCallContext.$stepID.withValue(step) { await tool.run(params["arguments"] ?? [:]) }
            var content: [JSON] = [["type": "text", "text": .string(result.text)]]
            if let image = result.image {
                content.append(["type": "image", "data": .string(image.data.base64EncodedString()), "mimeType": .string(image.type)])
            }
            return Self.result(id: id, ["content": .array(content), "isError": .bool(result.isError)])
        default:
            return Self.error(id: id, code: -32601, "Method not found")
        }
    }

    private static func result(id: JSON, _ result: JSON) -> JSON {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func error(id: JSON, code: Int, _ message: String) -> JSON {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }
}

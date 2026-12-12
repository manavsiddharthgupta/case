@testable import Brain
import CaseCore
import Foundation
import Testing

struct MCPHandlerTests {
    private let handler = MCPHandler(tools: [
        Tool(name: "echo", description: "Says it back.") { input in Tool.Result(input["text"]?.string ?? "") },
        Tool(name: "picture", description: "Shows a picture.") { _ in
            Tool.Result("A picture.", image: Tool.Image(data: Data([0xFF, 0xD8, 0xFF]), type: "image/jpeg"))
        },
    ])

    private func call(_ message: JSON) async throws -> JSON? {
        await handler.reply(to: try message.data())
    }

    // Claude Code says which tool call this is; a tool sees it, so its approval or outcome lands on its own step.
    @Test func aToolKnowsWhichStepItRunsFor() async throws {
        let handler = MCPHandler(tools: [Tool(name: "which", description: "Says its step.") { _ in Tool.Result(ToolCallContext.stepID ?? "none") }])
        let call: JSON = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "which", "_meta": ["claudecode/toolUseId": "toolu_9"]]]
        let tagged = await handler.reply(to: try call.data())
        #expect(tagged?["result"]?["content"]?.array?.first?["text"] == "toolu_9")
        let plain: JSON = ["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "which"]]
        let untagged = await handler.reply(to: try plain.data())
        #expect(untagged?["result"]?["content"]?.array?.first?["text"] == "none", "and nothing leaks from one call to the next")
    }

    @Test func initialize() async throws {
        let reply = try await call(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        #expect(reply?["id"] == 1)
        #expect(reply?["result"]?["protocolVersion"] == "2025-06-18")
        #expect(reply?["result"]?["capabilities"]?["tools"] != nil)
    }

    @Test func listsTools() async throws {
        let reply = try await call(["jsonrpc": "2.0", "id": "a", "method": "tools/list"])
        #expect(reply?["result"]?["tools"]?.array?.first?["name"] == "echo")
    }

    @Test func callsTool() async throws {
        let reply = try await call(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "echo", "arguments": ["text": "hi"]]])
        #expect(reply?["result"]?["content"]?.array?.first?["text"] == "hi")
        #expect(reply?["result"]?["isError"] == false)
    }

    @Test func aPictureFollowsTheText() async throws {
        let reply = try await call(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "picture"]])
        let content = reply?["result"]?["content"]?.array ?? []
        #expect(content.count == 2)
        #expect(content.first?["text"] == "A picture.")
        #expect(content.last?["type"] == "image")
        #expect(content.last?["data"] == "/9j/")
        #expect(content.last?["mimeType"] == "image/jpeg")
    }

    @Test func unknownToolAndMethodAreErrors() async throws {
        let tool = try await call(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "nope"]])
        let method = try await call(["jsonrpc": "2.0", "id": 4, "method": "resources/list"])
        #expect(tool?["error"]?["code"] == -32602)
        #expect(method?["error"]?["code"] == -32601)
    }

    @Test func notificationsGetNoReply() async throws {
        #expect(try await call(["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil)
    }

    @Test func badJSONIsAParseError() async {
        #expect(await handler.reply(to: Data("{".utf8))?["error"]?["code"] == -32700)
    }
}

struct HTTPRequestTests {
    @Test func waitsForTheWholeBody() {
        let head = "POST /mcp?x=1 HTTP/1.1\r\nAuthorization: Bearer t\r\nContent-Length: 4\r\n\r\n"
        #expect(HTTPRequest(Data((head + "ab").utf8)) == nil)

        let request = HTTPRequest(Data((head + "abcd").utf8))
        #expect(request?.method == "POST")
        #expect(request?.path == "/mcp")
        #expect(request?.headers["authorization"] == "Bearer t")
        #expect(request?.body == Data("abcd".utf8))
    }
}

struct HelperSetupTests {
    @Test func helpersAreGivenToClaudeWithTheirTools() throws {
        let research = ClaudeAgent.Helper(name: "research", description: "Researches.", instructions: "Search.", tools: ["WebSearch", "WebFetch"])
        let json = try JSON(data: Data(ClaudeAgent.helpersJSON([research]).utf8))
        #expect(json["research"]?["prompt"] == "Search." && json["research"]?["tools"] == ["WebSearch", "WebFetch"])
        #expect(json["research"]?["description"] == "Researches.")
        let twice = try JSON(data: Data(ClaudeAgent.helpersJSON([research, research]).utf8))
        #expect(twice["research"]?["prompt"] == "Search.", "the same name twice is one helper, not a crash")
    }
}

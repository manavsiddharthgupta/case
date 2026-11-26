@testable import Brain
import CaseCore
import Foundation
import Testing

struct ClaudeOutputTests {
    private func read(_ fixture: String) throws -> [ClaudeOutput.Item] {
        let url = try #require(Bundle.module.url(forResource: fixture, withExtension: "jsonl", subdirectory: "Fixtures"))
        var output = ClaudeOutput()
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").flatMap { output.read(Data($0.utf8)) }
    }

    @Test func webSearchTurn() throws {
        let items = try read("websearch")
        let text = items.compactMap { if case .event(.text(let text)) = $0 { text } else { nil } }.joined()
        let tools = items.compactMap { if case .event(.tool(let name, let input)) = $0 { (name, input) } else { nil } }

        #expect(tools.map(\.0) == ["WebSearch", "WebSearch"])
        #expect(tools[0].1["query"]?.string?.isEmpty == false)
        #expect(text.contains("F1") || text.contains("Grand Prix"))
        #expect(!text.hasPrefix("\n"))
        #expect(items.last == .finished(error: nil))
    }

    @Test func interruptedTurnEndsWithError() throws {
        let items = try read("interrupted")
        guard case .finished(let error) = items.last else { Issue.record("no result"); return }
        #expect(error != nil)
    }

    @Test func textAfterToolStepStartsNewParagraph() {
        var output = ClaudeOutput()
        let lines = [
            #"{"type":"stream_event","event":{"type":"message_start"}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Let me look."}}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hmm"}}}"#,
            #"{"type":"stream_event","event":{"type":"message_start"}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Found it."}}}"#,
        ]
        let text = lines.flatMap { output.read(Data($0.utf8)) }
            .compactMap { if case .event(.text(let text)) = $0 { text } else { nil } }
        #expect(text == ["Let me look.", "\n\n", "Found it."])
    }

    @Test func toolNamesLoseTheServerPrefix() {
        #expect(ClaudeOutput.shortName("mcp__case__open_app") == "open_app")
        #expect(ClaudeOutput.shortName("WebSearch") == "WebSearch")
    }

    @Test func initListsToolServers() {
        var output = ClaudeOutput()
        let line = #"{"type":"system","subtype":"init","model":"claude-sonnet","mcp_servers":[{"name":"case","status":"connected"}]}"#
        #expect(output.read(Data(line.utf8)) == [.started(model: "claude-sonnet", servers: ["case": "connected"])])
    }
}

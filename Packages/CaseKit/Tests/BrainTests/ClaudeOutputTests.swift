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
        let tools = items.compactMap { if case .event(.tool(let id, let name, let input, _)) = $0 { (id, name, input) } else { nil } }
        let finished = items.compactMap { if case .event(.toolFinished(let id, _, let sites)) = $0 { (id, sites) } else { nil } }

        #expect(tools.map(\.1) == ["WebSearch", "WebSearch"])
        #expect(tools[0].2["query"]?.string?.isEmpty == false)
        #expect(tools.allSatisfy { !$0.0.isEmpty } && Set(tools.map(\.0)).count == 2, "each step has its own id")
        #expect(finished.map(\.0) == tools.map(\.0), "each step finishes, in order")
        #expect(finished.allSatisfy { !$0.1.isEmpty && $0.1.count <= 6 && $0.1.allSatisfy { !$0.hasPrefix("www.") && !$0.contains("/") } },
                "each search names the sites it found")
        #expect(finished.first?.1.first == "aljazeera.com")
        #expect(text.contains("F1") || text.contains("Grand Prix"))
        #expect(!text.hasPrefix("\n"))
        #expect(items.last == .finished(error: nil))
    }

    @Test func aStepAndHowItEndedAreTiedByItsID() {
        var output = ClaudeOutput()
        let lines = [
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_1","name":"mcp__case__send_whatsapp","input":{"to":"Mom"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_1","is_error":true,"content":"not connected"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_2","name":"WebSearch","input":{}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_2","content":"results"}]}}"#,
            #"{"type":"user","message":{"content":"a plain message"}}"#,
        ]
        let events = lines.flatMap { output.read(Data($0.utf8)) }.compactMap { if case .event(let event) = $0 { event } else { nil } }
        #expect(events == [.tool(id: "toolu_1", name: "send_whatsapp", input: ["to": "Mom"]), .toolFinished(id: "toolu_1", failed: true),
                           .tool(id: "toolu_2", name: "WebSearch", input: [:]), .toolFinished(id: "toolu_2", failed: false)])
    }

    @Test func onlyAWebSearchThatWorkedNamesSites() {
        var output = ClaudeOutput()
        let lines = [
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"WebSearch","input":{}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"a","is_error":true,"content":"https://x.com"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"b","name":"mcp__case__read_page","input":{}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"b","content":"see https://bank.example.com/account"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c","name":"WebSearch","input":{}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"c","content":[{"type":"text","text":"https://WWW.Zomato.com/a https://zomato.com/b http://reddit.com"}]}]}}"#,
        ]
        let sites = lines.flatMap { output.read(Data($0.utf8)) }.compactMap { item -> [String]? in
            if case .event(.toolFinished(_, _, let sites)) = item { sites } else { nil }
        }
        #expect(sites == [[], [], ["zomato.com", "reddit.com"]], "not a failed search, not a page Case read, each site once")
    }

    // A helper's steps say which helper they're for, and its own words never stream into the answer.
    @Test func aHelpersStepsAreTiedToItAndItsWordsStayOut() {
        var output = ClaudeOutput()
        let lines = [
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"h","name":"Agent","input":{"subagent_type":"research"}}]}}"#,
            #"{"type":"assistant","parent_tool_use_id":"h","message":{"content":[{"type":"tool_use","id":"s","name":"WebSearch","input":{}}]}}"#,
            #"{"type":"stream_event","parent_tool_use_id":"h","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"helper notes"}}}"#,
            #"{"type":"user","parent_tool_use_id":"h","message":{"content":[{"type":"tool_result","tool_use_id":"s","content":"https://zomato.com"}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"h","content":"Rameshwaram Cafe"}]}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Try Rameshwaram."}}}"#,
        ]
        let events = lines.flatMap { output.read(Data($0.utf8)) }.compactMap { if case .event(let event) = $0 { event } else { nil } }
        #expect(events == [.tool(id: "h", name: "Agent", input: ["subagent_type": "research"]),
                           .tool(id: "s", name: "WebSearch", input: [:], parent: "h"),
                           .toolFinished(id: "s", failed: false, sites: ["zomato.com"]),
                           .toolFinished(id: "h", failed: false),
                           .text("Try Rameshwaram.")])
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

    @Test func stepsWithoutTextLeaveNoGaps() {
        var output = ClaudeOutput()
        let start = #"{"type":"stream_event","event":{"type":"message_start"}}"#
        let say = { (text: String) in #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}}"# }
        let lines = [start, say("Clearing the box.")] + Array(repeating: start, count: 10) + [say("Hampi was built by the Vijayanagara Empire.")]
        let text = lines.flatMap { output.read(Data($0.utf8)) }
            .compactMap { if case .event(.text(let text)) = $0 { text } else { nil } }
        #expect(text == ["Clearing the box.", "\n\n", "Hampi was built by the Vijayanagara Empire."])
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

private let start = #"{"type":"stream_event","event":{"type":"message_start"}}"#
private let finished = #"{"type":"result","is_error":false}"#

private func say(_ text: String) -> String {
    let quoted = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
    return #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":\#(quoted)}}}"#
}

private func think(_ text: String) -> String {
    #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"\#(text)"}}}"#
}

private func answer(_ lines: [String]) -> String {
    var output = ClaudeOutput()
    return lines.flatMap { output.read(Data($0.utf8)) }
        .compactMap { if case .event(.text(let text)) = $0 { text } else { nil } }
        .joined()
}

struct AnswerSpacingTests {
    @Test func toolsFirstThenTextStartsWithoutAGap() {
        #expect(answer([start, start, start, say("Found it.")]) == "Found it.")
    }

    @Test func textThenOnlyToolsEndsWithoutAGap() {
        #expect(answer([start, say("Looking now."), start, start, start]) == "Looking now.")
    }

    @Test func eachParagraphGetsOneEmptyLine() {
        #expect(answer([start, say("One."), start, say("Two."), start, start, say("Three.")]) == "One.\n\nTwo.\n\nThree.")
    }

    @Test func claudesOwnBreaksDontStack() {
        #expect(answer([start, say("Let me look.\n\n"), start, say("Found it.")]) == "Let me look.\n\nFound it.")
        #expect(answer([start, say("Let me look.\n"), start, say("Found it.")]) == "Let me look.\n\nFound it.")
        #expect(answer([start, say("Let me look."), say("\n\n"), start, say("Found it.")]) == "Let me look.\n\nFound it.")
    }

    @Test func breaksAtTheStartOfAParagraphAreDropped() {
        #expect(answer([start, say("One."), start, say("\n\n"), say("\nTwo.")]) == "One.\n\nTwo.")
    }

    @Test func aParagraphInPiecesGetsOneBreak() {
        #expect(answer([start, say("One."), start, say("Hampi "), say("was built "), say("by Vijayanagara.")])
            == "One.\n\nHampi was built by Vijayanagara.")
    }

    @Test func thinkingAloneMakesNoParagraph() {
        #expect(answer([start, say("One."), start, think("hmm"), start, say("Two.")]) == "One.\n\nTwo.")
    }

    @Test func aNewQuestionStartsFresh() {
        #expect(answer([start, say("First answer."), finished, start, say("Second answer.")]) == "First answer.Second answer.",
                "each question's answer is its own; nothing carries over")
    }
}

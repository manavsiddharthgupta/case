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

    /// Ten steps that only call tools leave one paragraph break, not ten rows of empty lines.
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

/// The answer as the notch builds it: every piece of text, joined.
private func answer(_ lines: [String]) -> String {
    var output = ClaudeOutput()
    return lines.flatMap { output.read(Data($0.utf8)) }
        .compactMap { if case .event(.text(let text)) = $0 { text } else { nil } }
        .joined()
}

/// The answer as the notch builds it, piece by piece, for every way Claude can space its writing around tool steps.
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

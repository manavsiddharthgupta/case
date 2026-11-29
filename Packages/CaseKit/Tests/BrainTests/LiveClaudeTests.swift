import AppKit
import Brain
import CaseCore
import Foundation
import Synchronization
import Testing

/// Runs the real `claude` with Case's real tool server. Uses the subscription, so only with CASE_LIVE=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] == "1"), .serialized)
struct LiveClaudeTests {
    private func agent(with tools: [Tool]) async throws -> (ClaudeAgent, ToolServer) {
        let server = try ToolServer(tools: tools)
        let config = try await server.start()
        let agent = ClaudeAgent(.init(model: "haiku", instructions: "Be brief. Use tools when asked.", builtInTools: [], toolServer: config))
        return (agent, server)
    }

    @Test func callsCaseTool() async throws {
        let calls = Mutex(0)
        let (agent, server) = try await agent(with: [
            Tool(name: "secret_word", description: "Returns today's secret word.") { _ in
                calls.withLock { $0 += 1 }
                return Tool.Result("pineapple")
            },
        ])
        defer { server.stop() }

        var text = "", tools: [String] = []
        for try await event in agent.send("Call secret_word and tell me the word.") {
            switch event {
            case .text(let piece): text += piece
            case .tool(let name, _): tools.append(name)
            }
        }
        #expect(tools == ["secret_word"])
        #expect(calls.withLock { $0 } == 1)
        #expect(text.lowercased().contains("pineapple"))
        await agent.reset()
    }

    @Test func seesAPictureFromCaseTool() async throws {
        let (agent, server) = try await agent(with: [
            Tool(name: "show_picture", description: "Shows a picture.") { _ in
                Tool.Result("Here's the picture.", image: Tool.Image(data: Self.picture(of: "MANGO"), type: "image/jpeg"))
            },
        ])
        defer { server.stop() }

        var text = ""
        for try await event in agent.send("Call show_picture and tell me the one word written in the picture.") {
            if case .text(let piece) = event { text += piece }
        }
        #expect(text.lowercased().contains("mango"))
        await agent.reset()
    }

    /// A white picture with one big word on it.
    private static func picture(of word: String) -> Data {
        let image = NSImage(size: NSSize(width: 600, height: 300), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            (word as NSString).draw(at: NSPoint(x: 60, y: 110), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 96), .foregroundColor: NSColor.black])
            return true
        }
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
    }

    @Test func interruptCancelsAndNextMessageWorks() async throws {
        let (agent, server) = try await agent(with: [])
        defer { server.stop() }

        let long = agent.send("Write a 1000 word story about a lighthouse.")
        var received = 0
        do {
            for try await _ in long {
                received += 1
                if received == 20 { await agent.interrupt() }
            }
            Issue.record("finished without being cancelled")
        } catch {
            #expect(error as? AgentError == .cancelled)
        }

        var text = ""
        for try await event in agent.send("Reply with just the word: ready") {
            if case .text(let piece) = event { text += piece }
        }
        #expect(text.lowercased().contains("ready"))
        #expect(!text.lowercased().contains("lighthouse"))
        await agent.reset()
    }
}

/// A confirmation can wait 2 minutes; Claude must still be waiting for the tool when the answer comes.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE_SLOW"] == "1"))
struct SlowToolTests {
    @Test(.timeLimit(.minutes(4)))
    func toolCanTakeLongerThanAConfirmation() async throws {
        let server = try ToolServer(tools: [
            Tool(name: "slow_word", description: "Returns a word after a while.") { _ in
                try? await Task.sleep(for: .seconds(130))
                return Tool.Result("marmalade")
            },
        ])
        defer { server.stop() }
        let agent = ClaudeAgent(.init(model: "haiku", instructions: "Be brief.", builtInTools: [], toolServer: try await server.start()))

        var text = ""
        for try await event in agent.send("Call slow_word and tell me the word.") {
            if case .text(let piece) = event { text += piece }
        }
        #expect(text.lowercased().contains("marmalade"))
        await agent.reset()
    }
}

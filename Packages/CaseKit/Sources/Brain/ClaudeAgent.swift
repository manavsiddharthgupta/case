import CaseCore
import Foundation
import os

/// One long-running `claude` process in stream-json mode: the same protocol Anthropic's Agent SDK
/// speaks underneath. It starts once and keeps the conversation until `reset()`.
public actor ClaudeAgent: Agent {
    public struct Setup: Sendable {
        public var model: String
        public var instructions: String
        public var builtInTools: [String]
        public var toolServer: String?

        public init(model: String = "sonnet", instructions: String, builtInTools: [String] = ["WebSearch"], toolServer: String? = nil) {
            self.model = model
            self.instructions = instructions
            self.builtInTools = builtInTools
            self.toolServer = toolServer
        }
    }

    /// Longer than a confirmation can wait, so a late yes never lands on a call Claude gave up on.
    private static let toolTimeout = "180000"
    private static let log = Logger(subsystem: "com.manav.case", category: "claude")

    private let setup: Setup
    private var process: Process?
    private var input: FileHandle?
    private var launching: Task<Void, any Error>?
    private var generation = 0
    private var output = ClaudeOutput()
    private var recentErrors = ""
    private var turn: AsyncThrowingStream<AgentEvent, any Error>.Continuation?
    /// Messages sent whose result hasn't arrived. Only the newest one's events are shown,
    /// so an interrupted reply still finishing can't leak into the next one.
    private var unanswered = 0

    public init(_ setup: Setup) {
        self.setup = setup
    }

    /// Launches `claude` ahead of the first message, so it answers without a startup wait.
    public func start() async throws {
        if process != nil { return }
        if let launching { return try await launching.value }
        let task = Task { try await launch() }
        launching = task
        defer { launching = nil }
        try await task.value
    }

    public nonisolated func send(_ text: String) -> AsyncThrowingStream<AgentEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: AgentEvent.self)
        Task { await begin(text, continuation) }
        return stream
    }

    public func interrupt() {
        guard let turn else { return }
        self.turn = nil
        turn.finish(throwing: AgentError.cancelled)
        try? write(["type": "control_request", "request_id": .string(UUID().uuidString), "request": ["subtype": "interrupt"]])
    }

    public func reset() {
        interrupt()
        generation += 1
        process?.terminate()
        process = nil
        input = nil
        unanswered = 0
        output = ClaudeOutput()
        Task { try? await start() }
    }

    /// Ends the conversation and the process, without starting a new one the way `reset()` does.
    public func shutDown() {
        interrupt()
        generation += 1
        process?.terminate()
        process = nil
        input = nil
        unanswered = 0
        output = ClaudeOutput()
    }

    private func begin(_ text: String, _ continuation: AsyncThrowingStream<AgentEvent, any Error>.Continuation) async {
        interrupt()
        do {
            try await start()
            turn = continuation
            try write(["type": "user", "message": ["role": "user", "content": [["type": "text", "text": .string(text)]]]])
            unanswered += 1
        } catch {
            turn = nil
            continuation.finish(throwing: error)
        }
    }

    private func write(_ message: JSON) throws {
        guard let input else { throw AgentError.stopped(nil) }
        try input.write(contentsOf: message.data() + [0x0A])
    }

    // MARK: Process

    private var arguments: [String] {
        var arguments = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--model", setup.model,
            "--setting-sources", "",
            "--disable-slash-commands",
            "--strict-mcp-config",
            "--no-session-persistence",
            "--tools", setup.builtInTools.joined(separator: ","),
            "--system-prompt", setup.instructions,
        ]
        var allowed = setup.builtInTools
        if let server = setup.toolServer {
            arguments += ["--mcp-config", server]
            allowed.append("mcp__case")
        }
        return arguments + ["--allowedTools", allowed.joined(separator: ",")]
    }

    private func launch() async throws {
        guard let claude = await ClaudeCLI.locate() else { throw AgentError.notInstalled }
        try FileManager.default.createDirectory(at: Paths.agent, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = claude
        process.currentDirectoryURL = Paths.agent
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["MCP_TOOL_TIMEOUT": Self.toolTimeout]) { $1 }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        generation += 1
        let generation = generation
        let lines = Self.chunks(of: stdout.fileHandleForReading)
        let errors = Self.chunks(of: stderr.fileHandleForReading)
        process.terminationHandler = { _ in Task { await self.exited(generation) } }

        try process.run()
        self.process = process
        input = stdin.fileHandleForWriting
        recentErrors = ""

        Task {
            var line = Data()
            for await chunk in lines {
                for byte in chunk {
                    if byte == 0x0A {
                        received(line, generation)
                        line.removeAll(keepingCapacity: true)
                    } else {
                        line.append(byte)
                    }
                }
            }
        }
        Task {
            for await chunk in errors {
                recentErrors = String((recentErrors + String(decoding: chunk, as: UTF8.self)).suffix(2000))
            }
        }
    }

    private func received(_ line: Data, _ generation: Int) {
        guard generation == self.generation else { return }
        for item in output.read(line) {
            switch item {
            case .started(_, let servers):
                if setup.toolServer != nil, servers["case"] != "connected" {
                    Self.log.error("Case's tools didn't connect: \(servers["case"] ?? "missing", privacy: .public)")
                }
            case .event(let event):
                if unanswered == 1 { turn?.yield(event) }
            case .finished(let error):
                unanswered = max(unanswered - 1, 0)
                guard unanswered == 0, let turn else { continue }
                self.turn = nil
                if let error {
                    turn.finish(throwing: AgentError.failed(error.isEmpty ? "Claude couldn't finish that." : error))
                } else {
                    turn.finish()
                }
            }
        }
    }

    private func exited(_ generation: Int) {
        guard generation == self.generation else { return }
        process = nil
        input = nil
        unanswered = 0
        output = ClaudeOutput()
        let details = recentErrors.trimmingCharacters(in: .whitespacesAndNewlines)
        turn?.finish(throwing: AgentError.stopped(details.isEmpty ? nil : details))
        turn = nil
    }

    private static func chunks(of handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
        }
    }
}

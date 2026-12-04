import CaseCore
import Foundation

/// Finds the user's own `claude` and checks it's ready to answer.
public enum ClaudeCLI {
    public enum Status: Sendable {
        case ready, notInstalled, signedOut
    }

    /// An answer Case can't read counts as ready, so a change in Claude Code's output never locks Case out.
    public static func status() async -> Status {
        guard let claude = await locate() else { return .notInstalled }
        let reply = try? JSON(data: await output(of: claude, ["auth", "status"]))
        return reply?["loggedIn"]?.bool == false ? .signedOut : .ready
    }

    /// The version of the user's Claude Code, like "2.1.4".
    public static func version() async -> String? {
        guard let claude = await locate() else { return nil }
        return versionNumber(in: String(decoding: await output(of: claude, ["--version"]), as: UTF8.self))
    }

    /// "2.1.4 (Claude Code)" is "2.1.4"; anything else is nil.
    static func versionNumber(in text: String) -> String? {
        text.firstMatch(of: /\d+(\.\d+)+/).map { String($0.output.0) }
    }

    /// One answer from a small model with no tools, for jobs like a day's summary. The text goes in on
    /// stdin, so it never shows in the process list. A stuck call would hold up every later run, so it's stopped
    /// after `timeout`.
    @concurrent
    public static func complete(_ text: String, instructions: String, model: String = "haiku",
                                timeout: Duration = .seconds(90)) async throws -> String {
        guard let claude = await locate() else { throw AgentError.notInstalled }
        try FileManager.default.createDirectory(at: Paths.agent, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = claude
        process.currentDirectoryURL = Paths.agent
        process.arguments = [
            "-p", "--model", model, "--output-format", "text", "--setting-sources", "", "--disable-slash-commands",
            "--strict-mcp-config", "--no-session-persistence", "--tools", "", "--system-prompt", instructions,
        ]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let pid = process.processIdentifier
        let deadline = Task {
            try await Task.sleep(for: timeout)
            kill(pid, SIGTERM)
        }
        defer { deadline.cancel() }
        try input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
        try input.fileHandleForWriting.close()
        let answer = String(decoding: (try? output.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw AgentError.failed("Claude couldn't answer.") }
        return answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Apps opened from Finder don't get the shell's PATH, so known spots come first.
    static func locate() async -> URL? {
        let home = URL.homeDirectory.path
        let known = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        if let path = known.first(where: FileManager.default.isExecutableFile) {
            return URL(filePath: path)
        }
        let found = await output(of: URL(filePath: "/bin/zsh"), ["-lc", "command -v claude"])
        let path = String(decoding: found, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return FileManager.default.isExecutableFile(atPath: path) ? URL(filePath: path) : nil
    }

    @concurrent
    private static func output(of program: URL, _ arguments: [String]) async -> Data {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return Data() }
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        return data
    }
}

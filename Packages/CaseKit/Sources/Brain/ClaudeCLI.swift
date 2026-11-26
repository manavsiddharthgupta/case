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

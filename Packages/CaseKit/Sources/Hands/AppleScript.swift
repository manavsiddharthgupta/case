import CaseCore
import Foundation

/// Runs a script in `osascript`, off the main thread. Values go in as arguments, never pasted into the
/// script. macOS asks the user once per app it controls.
enum AppleScript {
    enum Language: String {
        case javaScript = "JavaScript"
        case appleScript = "AppleScript"
    }

    enum Failure: LocalizedError {
        case notAllowed(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notAllowed(let app):
                "Case isn't allowed to control \(app). The user can turn it on in System Settings › Privacy & Security › Automation › Case."
            case .failed(let message): message
            }
        }
    }

    @concurrent
    static func run(_ script: String, language: Language = .javaScript, app: String, _ arguments: [String] = []) async throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-l", language.rawValue, "-e", script] + arguments
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            // -1743: the user said no, or hasn't been asked yet.
            if message.contains("-1743") { throw Failure.notAllowed(app) }
            throw Failure.failed(message.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? message)
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

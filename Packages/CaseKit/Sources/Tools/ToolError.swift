import Foundation

/// A tool's own message to Claude, like "Say which app."
struct ToolError: LocalizedError {
    var errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

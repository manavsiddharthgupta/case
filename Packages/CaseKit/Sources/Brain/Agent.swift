import CaseCore
import Foundation

/// One conversation with a coding agent (Claude now; Codex or any ACP agent later).
/// The notch only ever talks to this, never to a specific agent.
public protocol Agent: Sendable {
    /// Sends a message and streams the reply. A message sent while another is answering stops that one first.
    func send(_ text: String) -> AsyncThrowingStream<AgentEvent, any Error>
    /// Stops the current reply. Its stream ends with `AgentError.cancelled`.
    func interrupt() async
    /// Forgets the conversation; the next message starts a new one.
    func reset() async
}

public enum AgentEvent: Sendable, Equatable {
    case text(String)
    case tool(name: String, input: JSON)
}

public enum AgentError: LocalizedError, Equatable {
    case notInstalled
    case cancelled
    case stopped(String?)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled: "Claude Code isn't installed."
        case .cancelled: "Stopped."
        case .stopped(let details): ["Claude stopped unexpectedly.", details].compactMap(\.self).joined(separator: "\n")
        case .failed(let message): message
        }
    }
}

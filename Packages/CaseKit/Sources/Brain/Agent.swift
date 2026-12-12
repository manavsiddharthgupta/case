import CaseCore
import Foundation

public protocol Agent: Sendable {
    func send(_ text: String) -> AsyncThrowingStream<AgentEvent, any Error>
    func interrupt() async
    func reset() async
}

public enum AgentEvent: Sendable, Equatable {
    case text(String)
    // id is Claude's id for the call, the same one Case's tool server is given with it.
    case tool(id: String, name: String, input: JSON)
    // sites are the sites a web search found, by name only.
    case toolFinished(id: String, failed: Bool, sites: [String] = [])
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

import CaseCore
import Foundation

public protocol Agent: Sendable {
    func send(_ text: String) -> AsyncThrowingStream<AgentEvent, any Error>
    func interrupt() async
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

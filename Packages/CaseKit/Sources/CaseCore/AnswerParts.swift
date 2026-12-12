import Foundation

// What an answer is made of, in the order it happened: Case's words, and the steps it took between them. The notch and
// the window draw these, and a chat is saved as them, so a reopened chat looks the way it did.
public enum AnswerPart: Codable, Equatable, Sendable {
    case text(String)
    case step(Step)
}

extension [AnswerPart] {
    // Case's words, without its steps.
    public var text: String {
        compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    public var steps: [Step] {
        compactMap { if case .step(let step) = $0 { step } else { nil } }
    }
}

// One tool Case used while answering, with how it went.
public struct Step: Codable, Equatable, Sendable, Identifiable {
    public enum State: Codable, Equatable, Sendable {
        case running, done, failed
    }

    // An approval Case asked for before this step went ahead.
    public struct Approval: Codable, Equatable, Sendable {
        public enum Decision: String, Codable, Sendable {
            case waiting, allowed, cancelled
        }

        public var confirmation: Confirmation
        public var decision: Decision

        public init(_ confirmation: Confirmation, decision: Decision = .waiting) {
            self.confirmation = confirmation
            self.decision = decision
        }
    }

    // Claude's id for the tool call, which also comes with the call to Case's tools.
    public var id: String
    public var name: String
    // The app it was in, like WhatsApp, for the step's line.
    public var app: String?
    // What it's doing, like "Sending on WhatsApp", shown while it runs.
    public var label: String
    public var input: JSON
    public var state: State
    public var approval: Approval?
    // What came of it, in a few words, like "sent to Mom"; steps that say nothing have no line once the answer is done.
    public var outcome: String?

    public init(id: String, name: String, app: String? = nil, label: String, input: JSON = .object([:]), state: State = .running,
                approval: Approval? = nil, outcome: String? = nil) {
        self.id = id
        self.name = name
        self.app = app
        self.label = label
        self.input = input
        self.state = state
        self.approval = approval
        self.outcome = outcome
    }
}

// What a tool says came of its step, like "sent to Mom" or "couldn't send to Priya". A send also says which chat it
// answered, so that chat's card closes.
public struct StepOutcome: Sendable, Equatable {
    public var words: String
    public var failed: Bool
    public var answeredChat: String?

    public init(_ words: String, failed: Bool = false, answeredChat: String? = nil) {
        self.words = words
        self.failed = failed
        self.answeredChat = answeredChat
    }
}

public typealias ReportOutcome = @Sendable (StepOutcome) async -> Void

// Which step a tool is running for. Case's tool server sets it from the id Claude sends with each call, so an approval
// or an outcome lands on its own step.
public enum ToolCallContext {
    @TaskLocal public static var stepID: String?
}

// The message a question replied to, kept with the question so it shows as a quote again.
public struct QuotedMessage: Codable, Equatable, Sendable {
    public var app: String
    public var chat: String
    public var sender: String
    public var group: String?
    public var text: String

    public init(app: String, chat: String, sender: String, group: String? = nil, text: String) {
        self.app = app
        self.chat = chat
        self.sender = sender
        self.group = group
        self.text = text
    }
}

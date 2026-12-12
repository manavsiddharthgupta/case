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
    // What came of it, in a few words, like "sent to Mom", said by the tool itself.
    public var outcome: String?
    // How it reads once done, like "Searched “Mysuru train”", and how several alike are counted on one line.
    public var summary: String?
    public var count: Count?
    // Sites a web search found, by name only.
    public var sites: [String]?
    // Something it made that's worth seeing in the answer, like the reminder it set.
    public var card: Card?
    // A helper's own steps, when this step handed a job to a helper like Research.
    public var inner: [Step]?

    // How steps of one kind are counted, like "1 search" and "2 searches", and those that didn't work, like "1 didn't send".
    // The counts hold %d.
    public struct Count: Codable, Equatable, Sendable {
        public var one: String
        public var many: String
        public var failed: String

        public init(one: String, many: String, failed: String = "%d didn't work") {
            self.one = one
            self.many = many
            self.failed = failed
        }

        public func said(_ number: Int) -> String { String(format: number == 1 ? one : many, number) }
        public func saidFailed(_ number: Int) -> String { String(format: failed, number) }
    }

    // A reminder or note a step made, shown as a small card that opens it.
    public struct Card: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case reminder, note
        }

        public var kind: Kind
        public var title: String
        public var detail: String

        public init(_ kind: Kind, title: String, detail: String) {
            self.kind = kind
            self.title = title
            self.detail = detail
        }
    }

    public init(id: String, name: String, app: String? = nil, label: String, input: JSON = .object([:]), state: State = .running,
                approval: Approval? = nil, outcome: String? = nil, summary: String? = nil, count: Count? = nil,
                sites: [String]? = nil, card: Card? = nil, inner: [Step]? = nil) {
        self.id = id
        self.name = name
        self.app = app
        self.label = label
        self.input = input
        self.state = state
        self.approval = approval
        self.outcome = outcome
        self.summary = summary
        self.count = count
        self.sites = sites
        self.card = card
        self.inner = inner
    }

    public var isHelper: Bool { inner != nil }

    // Tools were renamed to start with their app, in December 2026; chats saved before keep the old names, and are read
    // with the new ones.
    static let renamedTools = [
        "system_info": "mac_info", "open_app": "apps_open", "close_app": "apps_quit", "open_url": "browser_open",
        "read_page": "screen_read", "look": "screen_look", "list_controls": "screen_controls", "click": "screen_click",
        "fill": "screen_fill", "press_keys": "screen_keys", "menu": "screen_menu", "scroll": "screen_scroll",
        "screenshot": "capture_screenshot", "record_screen": "capture_recording", "find_files": "files_find", "open_file": "files_open",
        "read_file": "files_read", "read_messages": "messages_read", "send_message": "messages_send", "read_whatsapp": "whatsapp_read",
        "send_whatsapp": "whatsapp_send", "add_note": "notes_add", "remove_note": "notes_remove", "search_notes": "notes_search",
        "day": "notes_day", "move_notes": "notes_move", "create_project": "projects_create", "rename_project": "projects_rename",
        "delete_project": "projects_delete", "add_reminder": "reminders_add", "list_reminders": "reminders_list",
        "finish_reminder": "reminders_finish", "find_meetings": "meetings_find", "read_meeting": "meetings_read",
    ]

    // This step, and its helper's, by the tools' names now.
    public var withCurrentNames: Step {
        var step = self
        step.name = Self.renamedTools[name] ?? name
        step.inner = inner?.map(\.withCurrentNames)
        return step
    }

    // This step and its helper's steps, in order.
    public var withInner: [Step] { [self] + (inner ?? []).flatMap(\.withInner) }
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

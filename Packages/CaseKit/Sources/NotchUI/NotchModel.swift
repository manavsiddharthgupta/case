import AppKit
import CaseCore
import Observation

@Observable
public final class NotchModel {
    public enum Mode: Equatable {
        case resting
        case listening
        case typing
        case conversation
        case hint(String)
        case notice(Notice)
        case setup(Setup)

        public var isHint: Bool {
            if case .hint = self { true } else { false }
        }

        public static func toComeBackTo(from current: Mode, before previous: Mode) -> Mode {
            switch current {
            case .typing, .listening, .hint: previous
            default: current
            }
        }
    }

    public var mode = Mode.resting
    public var heard = ""
    public var heardDraft = ""
    public var level = 0.0
    public var draft = ""
    public var exchanges: [Exchange] = [] {
        didSet { if exchanges.isEmpty { hidden = nil } }
    }
    public private(set) var hidden: Mode?
    public var recording: Recording?
    public var meetingLevel = 0.0
    public var offer: MeetingOffer?
    public var onOfferTake: () -> Void = {}
    public var onOfferDismiss: () -> Void = {}
    public var onMeetingPause: () -> Void = {}
    public var onMeetingResume: () -> Void = {}
    public var onMeetingStop: () -> Void = {}
    public var meetingNotes: MeetingNotesCard?
    public var onOpenMeetingNotes: (String) -> Void = { _ in }
    public var messageCard: IncomingMessage?
    public var isMessageCardHidden = false
    public var replyDraft = ""
    public var onWriteReply: () -> Void = {}
    public var onSendWrittenReply: (String) -> Void = { _ in }
    public var onRetryReply: () -> Void = {}
    public var notchSize = CGSize(width: 180, height: 32)
    public var screenHeight: CGFloat = NSScreen.main?.frame.height ?? 900
    public var hasNotch = true

    public var isOnboarding = false

    public var onSubmit: (String) -> Void = { _ in }
    public var onRetry: () -> Void = {}
    public var onClose: () -> Void = {}
    public var onSetup: (SetupButton) -> Void = { _ in }
    public var lookUpFile: (String) -> FileLookup = { _ in .notAFile }
    public var onOpenFile: (URL) -> Void = { _ in }

    public init() {}

    // A hidden message card is told about first: it's waiting for the user, a chat only for a tap.
    public var hiddenChat: HiddenChat? {
        if isMessageCardHidden { return .message }
        guard hidden != nil else { return nil }
        return exchanges.last?.status == .working ? .answering : .ready
    }

    public func hide() {
        guard !exchanges.isEmpty, mode != .resting else { return }
        hidden = mode.isHint ? .conversation : mode
        mode = .resting
    }

    public func bringBack() -> Mode? {
        guard let shown = hidden else { return nil }
        hidden = nil
        mode = shown
        return shown
    }

    public func forgetHidden() {
        hidden = nil
    }
}

public enum HiddenChat: Equatable {
    case answering, ready, message

    var label: String {
        switch self {
        case .answering: "Case is still answering"
        case .ready: "Case's answer is ready. Tap Option Command to see it."
        case .message: "A message is waiting. Tap Option Command to see it."
        }
    }
}

public struct Exchange: Equatable, Identifiable {
    public enum Status: Equatable {
        case working, done, stopped
        case failed(String)
    }

    public let id = UUID()
    public var question: String
    public var steps: [String] = []
    public var step: String?
    public var answer = ""
    public var status = Status.working
    public var used: [ChatLog.Used] = []

    public init(question: String) {
        self.question = question
    }
}

extension Exchange {
    public init(_ turn: ChatLog.Turn) {
        self.init(question: turn.question)
        answer = turn.answer
        steps = turn.steps
        used = turn.used
        status = switch turn.status {
        case .done: .done
        case .stopped, .unfinished: .stopped
        case .failed(let message): .failed(message)
        }
    }
}

public enum FileLookup: Equatable {
    case found(FileRef)
    case missing(String)
    case notAFile
}

public struct FileRef: Equatable, Hashable {
    public var url: URL
    public var folder: String

    public init(url: URL, folder: String) {
        self.url = url
        self.folder = folder
    }
}

public struct Notice: Equatable {
    public enum Style: Equatable {
        case copied
        case recorded
    }

    public var style: Style
    public var title: String
    public var detail: String
    public var picture: NSImage?

    public init(_ style: Style, title: String, detail: String = "", picture: NSImage? = nil) {
        self.style = style
        self.title = title
        self.detail = detail
        self.picture = picture
    }
}

public struct Recording: Equatable {
    public var name: String
    public var started: Date
    public var pausedFor: TimeInterval = 0
    public var pausedAt: Date?
    public var level: Double

    public init(name: String, started: Date, pausedFor: TimeInterval = 0, pausedAt: Date? = nil, level: Double = 0) {
        self.name = name
        self.started = started
        self.pausedFor = pausedFor
        self.pausedAt = pausedAt
        self.level = level
    }

    public var isPaused: Bool { pausedAt != nil }

    public var place: String { Self.place(name) }

    public static let room = "Meeting"
    public static let inPerson = "In person"

    public static func place(_ name: String) -> String {
        switch name {
        case "FaceTime", "WhatsApp": "On a \(call(name))"
        default: "In a \(call(name))"
        }
    }

    public static func call(_ name: String) -> String {
        switch name {
        case room: "meeting"
        case "Google Meet": "Google Meet"
        case "Microsoft Teams": "Teams call"
        case "Slack": "Slack huddle"
        case "": "call"
        default: "\(name) call"
        }
    }

    public var timerStart: Date { started + pausedFor }

    public func elapsed(at now: Date) -> TimeInterval {
        max(0, (pausedAt ?? now).timeIntervalSince(started) - pausedFor)
    }

    public static var sample: Recording {
        Recording(name: "Google Meet", started: .now - 724, level: 0.7)
    }
}

public enum Setup: Equatable {
    case checklist([SetupRow])
    case held(question: String, detail: String)
    case ready
}

public struct SetupRow: Equatable, Identifiable {
    public enum State: Equatable {
        case later
        case current(action: String)
        case waiting(action: String, sends: SetupButton, isWatched: Bool)
        case done(String)
    }

    public var id: String
    public var title: String
    public var why: String
    public var state: State

    public init(id: String, title: String, why: String, state: State) {
        self.id = id
        self.title = title
        self.why = why
        self.state = state
    }

    public var isDone: Bool {
        if case .done = state { true } else { false }
    }
}

public enum SetupButton: Sendable {
    case primary, reopen
}

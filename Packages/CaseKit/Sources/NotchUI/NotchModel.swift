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
        case meeting(Meeting)
        case setup(Setup)

        public var isHint: Bool {
            if case .hint = self { true } else { false }
        }

        /// What to come back to when typing or listening ends. Typing, listening and a hint, which goes away by
        /// itself, aren't places to come back to: what was there before them is.
        public static func toComeBackTo(from current: Mode, before previous: Mode) -> Mode {
            switch current {
            case .typing, .listening, .hint: previous
            default: current
            }
        }
    }

    public var mode = Mode.resting
    public var heard = ""
    public var level = 0.0
    public var draft = ""
    /// The conversation so far, oldest first.
    public var exchanges: [Exchange] = []
    /// A reminder that's due. It shows above whatever else is in the notch, so it's never held back.
    public var reminder: ReminderCard?
    public var notchSize = CGSize(width: 180, height: 32)
    /// The height of the screen the notch is on, which a long answer takes a share of. Set again each time the notch
    /// shows, in case it moved to another screen.
    public var screenHeight: CGFloat = NSScreen.main?.frame.height ?? 900
    /// False on screens without a notch, where Case stays hidden at rest.
    public var hasNotch = true

    /// While Case is getting to know the user, right after setup: the chat is onboarding's, so it can't be closed,
    /// and when Claude can't be reached it offers Try again.
    public var isOnboarding = false

    public var onSubmit: (String) -> Void = { _ in }
    public var onRetry: () -> Void = {}
    public var onClose: () -> Void = {}
    public var onSetup: (SetupButton) -> Void = { _ in }
    public var onReminderDone: (String) -> Void = { _ in }
    public var onReminderSnooze: (String) -> Void = { _ in }
    public var onNoticeUndo: () -> Void = {}
    /// What a path Claude wrote is: a file the user may open, one that's gone, or not a file at all.
    public var lookUpFile: (String) -> FileLookup = { _ in .notAFile }
    public var onOpenFile: (URL) -> Void = { _ in }

    public init() {}
}

public struct Exchange: Equatable, Identifiable {
    public enum Status: Equatable {
        case working, done, stopped
        case failed(String)
    }

    public let id = UUID()
    public var question: String
    /// Every tool Claude used, like "Searching your files".
    public var steps: [String] = []
    /// The tool running right now; cleared when Claude goes back to writing.
    public var step: String?
    public var answer = ""
    public var status = Status.working

    public init(question: String) {
        self.question = question
    }
}

extension Exchange {
    /// A question from a saved chat, as it ended. One that never got an answer shows as stopped.
    public init(_ turn: ChatLog.Turn) {
        self.init(question: turn.question)
        answer = turn.answer
        steps = turn.steps
        status = switch turn.status {
        case .done: .done
        case .stopped, .unfinished: .stopped
        case .failed(let message): .failed(message)
        }
    }
}

/// What a path in an answer turns out to be.
public enum FileLookup: Equatable {
    case found(FileRef)
    /// A path to one of the user's files that isn't there: moved or deleted. Its name, like "Lease.pdf", shown in
    /// the sentence instead of the path.
    case missing(String)
    /// Code, a command, or a place Case doesn't show.
    case notAFile
}

/// A file mentioned in an answer, shown as a card the user can click.
public struct FileRef: Equatable, Hashable {
    public var url: URL
    /// Where it lives, like "Downloads › personal-docs".
    public var folder: String

    public init(url: URL, folder: String) {
        self.url = url
        self.folder = folder
    }
}

/// A line or two about files Case read, from a `NoticeBoard`.
public struct Notice: Equatable {
    public enum Style: Equatable {
        /// "From Downloads: …", with Undo.
        case saved
        /// After Undo.
        case removed
        /// A file Case couldn't read.
        case problem
    }

    public var style: Style
    public var title: String
    public var detail: String

    public init(_ style: Style, title: String, detail: String = "") {
        self.style = style
        self.title = title
        self.detail = detail
    }

    public static let sample = Notice(.saved, title: "IndiGo BLR → DEL, 12 Dec", detail: "Booking · ₹6,240 · noted")
}

public struct ReminderCard: Equatable {
    public var id: String
    public var title: String
    /// Why it's showing now, like "You opened Slack".
    public var detail: String

    public init(id: String, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }

    public static let sample = ReminderCard(id: "sample", title: "Reply to Priya", detail: "You opened Slack")
}

public struct Meeting: Equatable {
    public var title: String
    public var detail: String
    public var started: Date

    public init(title: String, detail: String, started: Date) {
        self.title = title
        self.detail = detail
        self.started = started
    }

    public static var sample: Meeting {
        Meeting(title: "Design sync · Google Meet", detail: "Taking notes into today's note", started: .now - 872)
    }
}

/// Permission setup in the notch.
public enum Setup: Equatable {
    /// Everything Case needs before it answers, with what's done ticked off.
    case checklist([SetupRow])
    /// A question asked before setup was done: kept, and answered once it is.
    case held(question: String, detail: String)
    case ready
}

public struct SetupRow: Equatable, Identifiable {
    public enum State: Equatable {
        case later
        case current(action: String)
        /// The user is switching it on in System Settings. The button goes back there, or reopens Case; watched
        /// means Case notices the switch by itself, so it says it's waiting.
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

/// The buttons setup shows: the one on the current row, and Reopen.
public enum SetupButton: Sendable {
    case primary, reopen
}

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

    public var onSubmit: (String) -> Void = { _ in }
    public var onClose: () -> Void = {}
    public var onSetupAction: () -> Void = {}
    public var onReminderDone: (String) -> Void = { _ in }
    public var onReminderSnooze: (String) -> Void = { _ in }
    public var onNoticeUndo: () -> Void = {}
    /// Turns a path Claude wrote into a file the user may open, or nil if it isn't one.
    public var lookUpFile: (String) -> FileRef? = { _ in nil }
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

public struct Setup: Equatable {
    public var title: String
    public var detail: String
    public var action: String

    public init(title: String, detail: String, action: String) {
        self.title = title
        self.detail = detail
        self.action = action
    }
}

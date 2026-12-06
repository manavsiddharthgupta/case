import AppKit
import ImageIO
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
    /// A screenshot the user just took, sent to Claude with their next question.
    public var screenshot: Screenshot?
    public var exchanges: [Exchange] = []
    public var reminder: ReminderCard?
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
    public var notchSize = CGSize(width: 180, height: 32)
    public var screenHeight: CGFloat = NSScreen.main?.frame.height ?? 900
    public var hasNotch = true

    public var isOnboarding = false

    public var onSubmit: (String) -> Void = { _ in }
    public var onRetry: () -> Void = {}
    public var onClose: () -> Void = {}
    public var onSetup: (SetupButton) -> Void = { _ in }
    public var onReminderDone: (String) -> Void = { _ in }
    public var onReminderSnooze: (String) -> Void = { _ in }
    public var onNoticeUndo: () -> Void = {}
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
    public var screenshot: Screenshot?
    public var steps: [String] = []
    public var step: String?
    public var answer = ""
    public var status = Status.working

    public init(question: String, screenshot: Screenshot? = nil) {
        self.question = question
        self.screenshot = screenshot
    }
}

extension Exchange {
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

/// A screenshot going with a question, with a small picture of it loaded once so the chip never shows blank as it
/// moves from the input up to the question.
public struct Screenshot: Equatable {
    public var url: URL
    public var thumbnail: NSImage?

    public init(url: URL, thumbnail: NSImage? = nil) {
        self.url = url
        self.thumbnail = thumbnail
    }

    @concurrent
    public static func thumbnail(of url: URL) async -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 120,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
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
        case saved
        case removed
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
    public var detail: String

    public init(id: String, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }

    public static let sample = ReminderCard(id: "sample", title: "Reply to Priya", detail: "You opened Slack")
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

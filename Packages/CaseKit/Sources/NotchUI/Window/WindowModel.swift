import AppKit
import CaseCore
import Foundation
import Observation

@Observable
public final class WindowModel {
    public enum Page: Hashable {
        case chat, notes, reminders, watchedApps, meetings, aboutYou
    }

    public var page = Page.chat
    public var chats: [ChatLog.Chat] = []
    public var currentChatID: String?
    public var name = ""
    public var notes: [NoteDay] = []
    public var ideas: [String] = []
    public var openNoteDay: String?
    public var meetings: [MeetingRow] = []
    public var openMeeting: String?
    public var showsTranscript = false
    public var meetingDraft = ""
    public var meetingChange = MeetingChange.idle
    public var meetingChangeID: String?
    public var meetingUpdated: Set<String> = []
    public var aboutYou: [String] = []
    public var aboutYouDraft = ""
    public var aboutYouState = AboutYouState.idle
    public var aboutYouUpdated: Set<String> = []
    public var reminders: [ReminderRow] = []
    public var smartReminders: [SmartRow] = []
    public var watchedApps: [WatchedAppRow] = []
    public var vocabulary: [VocabularyEntry] = []
    public var showsVocabulary = false
    public var speechModelDownload: SpeechModelDownload?
    public var claude = ClaudeStatus(state: .starting)
    public var draft = ""
    public var isKey = false
    public var now: () -> Date = { .now }

    public var onAsk: (String) -> Void = { _ in }
    public var onStop: () -> Void = {}
    public var onNewChat: () -> Void = {}
    public var onOpenChat: (ChatLog.Chat) -> Void = { _ in }
    public var onDeleteChat: (ChatLog.Chat) -> Void = { _ in }
    public var onChangeAboutYou: (String) -> Void = { _ in }
    public var onCompleteReminder: (ReminderRow) -> Void = { _ in }
    public var onDeleteSmartReminder: (SmartRow) -> Void = { _ in }
    public var onRemindAction: (MeetingRow, MeetingRow.Action) -> Void = { _, _ in }
    public var onChangeMeeting: (MeetingRow, String) -> Void = { _, _ in }
    public var onTakeNotes: () -> Void = {}
    public var onRetryMeetingNotes: (String) -> Void = { _ in }
    public var onDeleteMeeting: (String) -> Void = { _ in }
    public var onShow: (Page) -> Void = { _ in }
    public var onChangeVocabulary: ([VocabularyEntry]) -> Void = { _ in }
    public var onRetrySpeechModel: () -> Void = {}
    public var onAddWatchedApps: () -> Void = {}
    public var onTurnWatchedApp: (WatchedAppRow, Bool) -> Void = { _, _ in }
    public var onRemoveWatchedApp: (WatchedAppRow) -> Void = { _ in }

    public init() {}
}

public struct NoteDay: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var date: String
    public var summary: String?
    public var notes: [NoteRow]
    public var start: Date?

    public init(id: String, title: String, date: String, summary: String?, notes: [NoteRow], start: Date? = nil) {
        self.id = id
        self.title = title
        self.date = date
        self.summary = summary
        self.notes = notes
        self.start = start
    }
}

public struct NoteRow: Identifiable, Equatable {
    public var id: String
    public var time: String
    public var text: String
    public var tag: String?
    public var amount: String?
    public var from: String?

    public init(id: String, time: String, text: String, tag: String? = nil, amount: String? = nil, from: String? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.tag = tag
        self.amount = amount
        self.from = from
    }
}

public enum MeetingChange: Equatable {
    case idle, working
    case changed(String)
    case answered(String)
    case failed(String)
}

public enum AboutYouState: Equatable {
    case idle, working, updated, unchanged
    case failed(String)
}

public struct ReminderRow: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var due: String?
    public var isLate: Bool
    public var isRepeating: Bool

    public init(id: String, title: String, due: String? = nil, isLate: Bool = false, isRepeating: Bool = false) {
        self.id = id
        self.title = title
        self.due = due
        self.isLate = isLate
        self.isRepeating = isRepeating
    }
}

public struct SmartRow: Identifiable, Equatable {
    public enum Kind: Equatable {
        case app, file, reply
    }

    public var id: String
    public var text: String
    public var kind: Kind
    public var when: String
    public var state: String?

    public init(id: String, text: String, kind: Kind, when: String, state: String? = nil) {
        self.id = id
        self.text = text
        self.kind = kind
        self.when = when
        self.state = state
    }
}

/// An app Case watches for new messages, as the Watched apps page shows it.
public struct WatchedAppRow: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var icon: NSImage?
    public var isOn: Bool
    /// The app is no longer installed, so it can't be watched.
    public var isMissing: Bool

    public init(id: String, name: String, icon: NSImage? = nil, isOn: Bool, isMissing: Bool = false) {
        self.id = id
        self.name = name
        self.icon = icon
        self.isOn = isOn
        self.isMissing = isMissing
    }

    public static func == (a: WatchedAppRow, b: WatchedAppRow) -> Bool {
        a.id == b.id && a.name == b.name && a.isOn == b.isOn && a.isMissing == b.isMissing && (a.icon == nil) == (b.icon == nil)
    }
}

public struct ClaudeStatus: Equatable {
    public enum State: Equatable {
        case starting, ready, settingUp, signedOut, notInstalled
    }

    public var state: State
    public var version: String?

    public init(state: State, version: String? = nil) {
        self.state = state
        self.version = version
    }
}

public struct MeetingRow: Identifiable, Equatable {
    public enum State: Equatable {
        case recording, writing, done
        case failed
    }

    public struct Section: Equatable, Identifiable {
        public var id: Int
        public var heading: String
        public var points: [String]

        public init(_ heading: String, _ points: [String], id: Int? = nil) {
            self.id = id ?? heading.hashValue
            self.heading = heading
            self.points = points
        }
    }

    public struct Action: Equatable, Identifiable {
        public var id: String
        public var text: String
        public var owner: String?
        public var when: String?
        public var isReminded: Bool

        public init(_ text: String, id: String? = nil, owner: String? = nil, when: String? = nil, isReminded: Bool = false) {
            self.id = id ?? text
            self.text = text
            self.owner = owner
            self.when = when
            self.isReminded = isReminded
        }
    }

    public struct Line: Equatable, Identifiable {
        public var id: Int
        public var speaker: String
        public var isYou: Bool
        public var time: String
        public var text: String

        public init(_ speaker: String, _ time: String, _ text: String, isYou: Bool = false, id: Int? = nil) {
            self.id = id ?? "\(time) \(speaker) \(text)".hashValue
            self.speaker = speaker
            self.isYou = isYou
            self.time = time
            self.text = text
        }
    }

    public var id: String
    public var title: String
    public var app: String?
    public var start: Date
    public var time: String
    public var duration: String
    public var people: [String]
    public var state: State
    public var summary: String?
    public var sections: [Section]
    public var actions: [Action]
    public var transcript: [Line]

    public init(id: String, title: String, app: String?, start: Date, time: String, duration: String, people: [String] = [],
                state: State = .done, summary: String? = nil, sections: [Section] = [], actions: [Action] = [], transcript: [Line] = []) {
        self.id = id
        self.title = title
        self.app = app
        self.start = start
        self.time = time
        self.duration = duration
        self.people = people
        self.state = state
        self.summary = summary
        self.sections = sections
        self.actions = actions
        self.transcript = transcript
    }
}

extension MeetingRow {
    public var written: [String] {
        [title] + (summary.map { [$0] } ?? []) + sections.flatMap { [$0.heading] + $0.points } + actions.map(\.text)
    }

    public func newlyWritten(since before: MeetingRow) -> Set<String> {
        Set(written).subtracting(before.written)
    }

    public static func minutes(from start: Date, to end: Date) -> String {
        let minutes = max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
        return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

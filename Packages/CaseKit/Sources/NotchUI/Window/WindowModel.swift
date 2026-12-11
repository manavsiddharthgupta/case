import CaseCore
import Foundation
import Observation

@Observable
public final class WindowModel {
    public enum Page: Hashable {
        case chat, notes, reminders, meetings, memory, connect
    }

    public var page = Page.chat
    public var chats: [ChatLog.Chat] = []
    public var currentChatID: String?
    public var name = ""
    public var notes: [NoteDay] = []
    public var ideas: [String] = []
    public var notesProject: String?
    public var projects: [ProjectRow] = []
    public var focusedReminder: String?
    public var meetings: [MeetingRow] = []
    public var openMeeting: String?
    public var showsTranscript = false
    public var meetingDraft = ""
    public var meetingChange = MeetingChange.idle
    public var meetingChangeID: String?
    public var meetingUpdated: Set<String> = []
    public var memoryTab = MemoryTab.you
    public var aboutYou: [String] = []
    public var people: [PersonRow] = []
    public var openPerson: String?
    public var apps: [AppRow] = []
    public var openApp: String?
    public var memoryDraft = ""
    public var memoryState = MemoryState.idle
    public var builtInApps: [BuiltInAppRow] = []
    public var whatsApp = WhatsAppLink.notConnected
    public var reminderDays: [ReminderDay] = []
    public var remindersAllowed = true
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
    public var onChangeMemory: (MemoryEdit, String) -> Void = { _, _ in }
    public var onForgetPerson: (String) -> Void = { _ in }
    public var onClearApp: (String) -> Void = { _ in }
    public var onCompleteReminder: (ReminderRow) -> Void = { _ in }
    public var onRenameProject: (String, String) -> Void = { _, _ in }
    public var onDeleteProject: (String) -> Void = { _ in }
    public var onAllowReminders: () -> Void = {}
    public var onRemindAction: (MeetingRow, MeetingRow.Action) -> Void = { _, _ in }
    public var onChangeMeeting: (MeetingRow, String) -> Void = { _, _ in }
    public var onTakeNotes: () -> Void = {}
    public var onRetryMeetingNotes: (String) -> Void = { _ in }
    public var onDeleteMeeting: (String) -> Void = { _ in }
    public var onShow: (Page) -> Void = { _ in }
    public var onChangeVocabulary: ([VocabularyEntry]) -> Void = { _ in }
    public var onRetrySpeechModel: () -> Void = {}
    public var onAllowApp: (String) -> Void = { _ in }
    public var onConnectWhatsApp: () -> Void = {}
    public var onCancelWhatsApp: () -> Void = {}
    public var onDisconnectWhatsApp: () -> Void = {}

    public private(set) var removing: [Removal: UUID] = [:]
    var undoFor: Duration = .seconds(6)

    public init() {}

    public func forget(_ id: String) {
        if openPerson == id { openPerson = nil }
        afterUndo(.person(id)) { $0.onForgetPerson(id) }
    }

    public func clearApp(_ id: String) {
        if openApp == id { openApp = nil }
        afterUndo(.app(id)) { $0.onClearApp(id) }
    }

    public var reminders: [ReminderRow] { reminderDays.flatMap(\.rows) }

    public func markReminder(_ id: String, done: Bool) {
        for day in reminderDays.indices {
            if let row = reminderDays[day].rows.firstIndex(where: { $0.id == id }) { reminderDays[day].rows[row].isDone = done }
        }
    }

    public var shownProjects: [ProjectRow] { projects.filter { removing[.project($0.name)] == nil } }

    public func deleteProject(_ name: String) {
        if notesProject == name { notesProject = nil }
        afterUndo(.project(name)) { $0.onDeleteProject(name) }
    }

    public func undo(_ removal: Removal) {
        removing[removal] = nil
    }

    private func afterUndo(_ removal: Removal, _ action: @escaping (WindowModel) -> Void) {
        let token = UUID()
        removing[removal] = token
        Task { [weak self, undoFor] in
            try? await Task.sleep(for: undoFor)
            guard let self, self.removing[removal] == token else { return }
            self.removing[removal] = nil
            action(self)
        }
    }
}

public struct NoteDay: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var date: String
    public var notes: [NoteRow]

    public init(id: String, title: String, date: String, notes: [NoteRow]) {
        self.id = id
        self.title = title
        self.date = date
        self.notes = notes
    }

}

public struct ProjectRow: Identifiable, Equatable {
    public var name: String
    public var notes: Int

    public init(name: String, notes: Int) {
        self.name = name
        self.notes = notes
    }

    public var id: String { name }
}

public struct NoteRow: Identifiable, Equatable {
    public var id: String
    public var time: String
    public var text: String
    public var project: String?
    public var link: URL?
    public var file: String?
    public var reminder: String?
    public var isLearned: Bool

    public init(id: String, time: String, text: String, project: String? = nil, link: URL? = nil, file: String? = nil, reminder: String? = nil,
                isLearned: Bool = false) {
        self.id = id
        self.time = time
        self.text = text
        self.project = project
        self.link = link
        self.file = file
        self.reminder = reminder
        self.isLearned = isLearned
    }

    public var site: String? { link?.host().map { $0.replacing(/^www\./, with: "") } }
}

public enum MeetingChange: Equatable {
    case idle, working
    case changed(String)
    case answered(String)
    case failed(String)
}

public enum MemoryTab: Hashable {
    case you, people, apps
}

public enum Removal: Hashable {
    case person(String)
    case app(String)
    case project(String)
}

public enum MemoryEdit: Equatable {
    case you, people, apps
}

public struct PersonRow: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var note: String

    public init(id: String, name: String, note: String) {
        self.id = id
        self.name = name
        self.note = note
    }
}

public struct AppRow: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var note: String

    public init(id: String, name: String, note: String) {
        self.id = id
        self.name = name
        self.note = note
    }
}

public struct BuiltInAppRow: Identifiable, Equatable {
    public var id: String
    public var name: String
    public var use: String
    public var isAllowed: Bool

    public init(id: String, name: String, use: String, isAllowed: Bool) {
        self.id = id
        self.name = name
        self.use = use
        self.isAllowed = isAllowed
    }
}

public enum MemoryState: Equatable {
    case idle, working, updated, unchanged
    case asking(String)
    case failed(String)
}

public struct ReminderDay: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var date: String
    public var rows: [ReminderRow]

    public init(id: String, title: String, date: String, rows: [ReminderRow]) {
        self.id = id
        self.title = title
        self.date = date
        self.rows = rows
    }
}

public struct ReminderRow: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var due: String?
    public var isLate: Bool
    public var isRepeating: Bool
    public var isDone: Bool

    public init(id: String, title: String, due: String? = nil, isLate: Bool = false, isRepeating: Bool = false, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.due = due
        self.isLate = isLate
        self.isRepeating = isRepeating
        self.isDone = isDone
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

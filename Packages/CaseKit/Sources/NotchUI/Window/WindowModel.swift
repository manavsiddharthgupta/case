import CaseCore
import Foundation
import Observation

/// What Case's window shows besides the chat, which it shares with the notch through `NotchModel`. The app fills
/// it from the notes, the activity log and reminders, and answers its callbacks; the window only draws it.
@Observable
public final class WindowModel {
    public enum Page: Hashable {
        case chat, notes, reminders, meetings, aboutYou
    }

    public var page = Page.chat
    /// Every saved chat, the one used last first.
    public var chats: [ChatLog.Chat] = []
    /// The chat the conversation belongs to, once it's been asked in or opened from Recent.
    public var currentChatID: String?
    /// What to call the user in the greeting.
    public var name = ""
    public var notes: [NoteDay] = []
    /// Questions under a fresh chat's box, written from the user's notes.
    public var ideas: [String] = []
    /// The day open on the Notes page, by its id; nil shows every day as a card.
    public var openNoteDay: String?
    /// Every meeting Case took notes in, newest first, the one recording now at the top.
    public var meetings: [MeetingRow] = []
    /// The meeting open on the Meetings page, by its id; nil lists them all.
    public var openMeeting: String?
    /// The open meeting's transcript is showing beside its notes.
    public var showsTranscript = false
    /// What the user is typing on the open meeting's page, to fix its notes or ask about it.
    public var meetingDraft = ""
    /// How the last thing typed there went, and for which meeting.
    public var meetingChange = MeetingChange.idle
    public var meetingChangeID: String?
    /// The pieces of its notes that change just wrote, lit for a moment.
    public var meetingUpdated: Set<String> = []
    /// What Case always knows about the user, a line each.
    public var aboutYou: [String] = []
    /// What the user is typing to change it.
    public var aboutYouDraft = ""
    public var aboutYouState = AboutYouState.idle
    /// Lines Case just changed or added, shown lit for a moment.
    public var aboutYouUpdated: Set<String> = []
    /// Reminders from the Reminders app that aren't done, soonest first.
    public var reminders: [ReminderRow] = []
    /// Reminders that wait for something on the Mac instead of a time.
    public var smartReminders: [SmartRow] = []
    /// Claude Code, for the line at the bottom of the sidebar.
    public var claude = ClaudeStatus(state: .starting)
    public var draft = ""
    /// The window has the keyboard, so Esc and Return are its own and not the notch's.
    public var isKey = false
    /// The time the greeting and dates are for.
    public var now: () -> Date = { .now }

    public var onAsk: (String) -> Void = { _ in }
    public var onStop: () -> Void = {}
    public var onNewChat: () -> Void = {}
    public var onOpenChat: (ChatLog.Chat) -> Void = { _ in }
    public var onDeleteChat: (ChatLog.Chat) -> Void = { _ in }
    /// The user told Case what to change about them, like "Saurabh is a colleague".
    public var onChangeAboutYou: (String) -> Void = { _ in }
    public var onCompleteReminder: (ReminderRow) -> Void = { _ in }
    public var onDeleteSmartReminder: (SmartRow) -> Void = { _ in }
    /// Add one of a meeting's action items to Reminders.
    public var onRemindAction: (MeetingRow, MeetingRow.Action) -> Void = { _, _ in }
    /// Fix one meeting's notes, or ask about it, from its page.
    public var onChangeMeeting: (MeetingRow, String) -> Void = { _, _ in }
    /// Take notes for a meeting in a room, from the page's button.
    public var onTakeNotes: () -> Void = {}
    /// Try writing a meeting's notes again, after Claude couldn't.
    public var onRetryMeetingNotes: (String) -> Void = { _ in }
    /// Delete a meeting, notes and transcript, from its row's menu.
    public var onDeleteMeeting: (String) -> Void = { _ in }
    /// The window came to the front or changed page: a chance to read fresh notes, chats and reminders.
    public var onShow: (Page) -> Void = { _ in }

    public init() {}
}

/// A day of notes, newest day first in the list.
public struct NoteDay: Identifiable, Equatable {
    public var id: String
    /// "Today", "Yesterday", or the weekday.
    public var title: String
    /// Like "Thursday, 3 December".
    public var date: String
    /// The 11 pm summary, once the day's been summed up.
    public var summary: String?
    public var notes: [NoteRow]
    /// When the day starts, to group days by week and month.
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
    /// Like "14:05".
    public var time: String
    public var text: String
    /// What kind of record it is, like "Bill", when it has one.
    public var tag: String?
    /// Like "₹649".
    public var amount: String?
    /// Where it was noted from, like "Downloads".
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

/// Typing on a meeting's page: Case changing its notes, what it changed, or its answer.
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

/// A reminder from the Reminders app.
public struct ReminderRow: Identifiable, Equatable {
    public var id: String
    public var title: String
    /// Like "Today, 6:00 PM", or nil without a date.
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

/// A smart reminder: what it says, and what sets it off.
public struct SmartRow: Identifiable, Equatable {
    public enum Kind: Equatable {
        case app, file, reply
    }

    public var id: String
    public var text: String
    public var kind: Kind
    /// Like "When Chrome opens".
    public var when: String
    /// Like "Snoozed until 4:30 PM", while it isn't waiting.
    public var state: String?

    public init(id: String, text: String, kind: Kind, when: String, state: String? = nil) {
        self.id = id
        self.text = text
        self.kind = kind
        self.when = when
        self.state = state
    }
}

/// How Claude Code is, for the bottom of the sidebar.
public struct ClaudeStatus: Equatable {
    public enum State: Equatable {
        case starting, ready, settingUp, signedOut, notInstalled
    }

    public var state: State
    /// Like "2.1.4".
    public var version: String?

    public init(state: State, version: String? = nil) {
        self.state = state
        self.version = version
    }
}

/// A meeting on the Meetings page: when and with whom, the notes Case wrote, what to do after, and what was said.
public struct MeetingRow: Identifiable, Equatable {
    public enum State: Equatable {
        case recording, writing, done
        /// Claude couldn't write the notes; the transcript is kept.
        case failed
    }

    /// A part of the notes, like "Login API": a heading and its points.
    public struct Section: Equatable, Identifiable {
        /// Its place in the notes: two sections can share a heading.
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
        /// Who said they'd do it, when it wasn't the user.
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
        /// Its place in the transcript: the same "Yeah." can come twice in a second.
        public var id: Int
        public var speaker: String
        public var isYou: Bool
        /// "4:05" into the meeting.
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
    /// "Google Meet", "Zoom", or nil for one in a room.
    public var app: String?
    public var start: Date
    /// "2:00 PM".
    public var time: String
    /// "24 min".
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
    /// Every piece of the notes a reader sees, top to bottom: the title, summary, headings, points and action items.
    public var written: [String] {
        [title] + (summary.map { [$0] } ?? []) + sections.flatMap { [$0.heading] + $0.points } + actions.map(\.text)
    }

    /// The pieces of these notes that weren't in `before`, to light up after a change.
    public func newlyWritten(since before: MeetingRow) -> Set<String> {
        Set(written).subtracting(before.written)
    }

    /// "24 min", or "1 h 5 min"; under a minute is "1 min".
    public static func minutes(from start: Date, to end: Date) -> String {
        let minutes = max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
        return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

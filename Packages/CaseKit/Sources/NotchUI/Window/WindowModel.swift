import CaseCore
import Foundation
import Observation

/// What Case's window shows besides the chat, which it shares with the notch through `NotchModel`. The app fills
/// it from the notes, the activity log and reminders, and answers its callbacks; the window only draws it.
@Observable
public final class WindowModel {
    public enum Page: Hashable {
        case chat, notes, reminders, aboutYou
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

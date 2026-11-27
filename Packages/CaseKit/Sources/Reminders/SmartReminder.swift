import Foundation

/// A reminder that waits for something to happen on the Mac, rather than for a time.
public struct SmartReminder: Codable, Sendable, Equatable, Identifiable {
    public enum Trigger: Codable, Sendable, Equatable {
        /// The app comes to the front. Matched by bundle ID, so "Chrome" and "Google Chrome" are the same.
        case appOpens(bundleID: String, name: String)
        /// A new file lands in Downloads with every word of one of the phrases in its name.
        case fileArrives(phrases: [String])
        /// Goes off at `at`, but only if the person hasn't messaged since the reminder was set.
        case noReply(name: String, address: String, at: Date)
        /// Goes off at a time with a prepared detail, like the morning list of what's due.
        case at(Date, detail: String)
    }

    public enum State: Codable, Sendable, Equatable {
        case waiting
        /// Queued or on screen. It shows again after a restart until it's done or snoozed.
        case shown(detail: String)
        case snoozed(until: Date)
    }

    public let id: String
    public var text: String
    public var trigger: Trigger
    public let created: Date
    public var state = State.waiting
}

/// A reminder that's due, for the notch card.
public struct ReminderAlert: Sendable, Equatable {
    public var id: String
    public var text: String
    /// Why it went off now, like "You opened Slack" or "Missed at 9:00 pm · Priya hasn't replied".
    public var detail: String
}

/// A file in Downloads and when it appeared there.
public struct ArrivedFile: Sendable, Equatable {
    public var name: String
    public var created: Date

    public init(name: String, created: Date) {
        self.name = name
        self.created = created
    }

    /// Browsers write to a temporary name until the download finishes.
    var isFinished: Bool {
        let partial = [".crdownload", ".download", ".part", ".partial"]
        return !name.hasPrefix(".") && !partial.contains { name.lowercased().hasSuffix($0) }
    }

    /// Every word of the phrase starts a word of the name: "airtel invoice" matches "Airtel_Invoices-Nov.pdf".
    func matches(_ phrase: String) -> Bool {
        let nameWords = Self.words(name)
        let wanted = Self.words(phrase)
        return !wanted.isEmpty && wanted.allSatisfy { word in nameWords.contains { $0.hasPrefix(word) } }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

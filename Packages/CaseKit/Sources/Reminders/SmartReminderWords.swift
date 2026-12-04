import CaseCore
import Foundation

extension SmartReminder {
    public enum Kind: Sendable, Equatable {
        case app, file, reply
    }

    public var kind: Kind {
        switch trigger {
        case .appOpens: .app
        case .fileArrives: .file
        case .noReply: .reply
        }
    }

    /// What sets it off, like "When Chrome opens".
    public func when(now: Date = .now, calendar: Calendar = .current) -> String {
        switch trigger {
        case .appOpens(_, let name):
            return "When \(name.isEmpty ? "the app" : name) opens"
        case .fileArrives(let phrases):
            let named = phrases.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { "“\($0)”" }
            return named.isEmpty ? "When a new file lands in Downloads" : "When " + named.joined(separator: " or ") + " lands in Downloads"
        case .noReply(let name, _, let at):
            let day = FriendlyDate.day(at, now: now, calendar: calendar)
            // "Today, 6:00 PM" reads as "At 6:00 PM"; another day keeps its name: "Tomorrow, 9:00 AM".
            let said = day.hasPrefix("Today, ") ? "At " + day.dropFirst("Today, ".count) : day
            return said + " if \(name.isEmpty ? "they haven't" : name + " hasn't") replied"
        }
    }

    /// How it is when it isn't just waiting, like "Snoozed until 4:30 PM".
    public func stateText(calendar: Calendar = .current) -> String? {
        switch state {
        case .waiting: nil
        case .shown: "Showing now"
        case .snoozed(let until): "Snoozed until " + FriendlyDate.time(until, calendar: calendar)
        }
    }
}

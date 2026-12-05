import CaseCore
import Foundation

public struct SmartReminder: Codable, Sendable, Equatable, Identifiable {
    public enum Trigger: Codable, Sendable, Equatable {
        case appOpens(bundleID: String, name: String)
        case fileArrives(phrases: [String])
        case noReply(name: String, address: String, at: Date)
    }

    public enum State: Codable, Sendable, Equatable {
        case waiting
        case shown(detail: String)
        case snoozed(until: Date)
    }

    public let id: String
    public var text: String
    public var trigger: Trigger
    public let created: Date
    public var state = State.waiting
}

public struct ReminderAlert: Sendable, Equatable {
    public var id: String
    public var text: String
    public var detail: String
}

public struct ArrivedFile: Sendable, Equatable {
    public var name: String
    public var created: Date

    public init(name: String, created: Date) {
        self.name = name
        self.created = created
    }

    var isFinished: Bool { !Downloads.isUnfinished(name) }

    func matches(_ phrase: String) -> Bool {
        let nameWords = Self.words(name)
        let wanted = Self.words(phrase)
        return !wanted.isEmpty && wanted.allSatisfy { word in nameWords.contains { $0.hasPrefix(word) } }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

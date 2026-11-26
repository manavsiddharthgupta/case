import CaseCore
import Foundation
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
    public var notchSize = CGSize(width: 180, height: 32)

    public var onSubmit: (String) -> Void = { _ in }
    public var onClose: () -> Void = {}
    public var onSetupAction: () -> Void = {}

    public init() {}
}

public struct Exchange: Equatable, Identifiable {
    public enum Status: Equatable {
        case working, done, stopped
        case failed(String)
    }

    public let id = UUID()
    public var question: String
    public var steps: [String] = []
    public var answer = ""
    public var status = Status.working

    public init(question: String) {
        self.question = question
    }
}

public struct Notice: Equatable {
    public var title: String
    public var detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    public static let sample = Notice(title: "IndiGo BLR → DEL, 12 Dec", detail: "₹6,240 · from Downloads")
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

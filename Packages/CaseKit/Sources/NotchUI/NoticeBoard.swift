import Foundation

public struct NoticeBoard {
    public struct SavedFile: Equatable, Sendable {
        public var file: String
        public var title: String
        public var label: String
        public var amount: String?
        public var arrived: Date

        public init(file: String, title: String, label: String, amount: String? = nil, arrived: Date) {
            self.file = file
            self.title = title
            self.label = label
            self.amount = amount
            self.arrived = arrived
        }
    }

    /// New messages in an app the user is watching.
    public struct Message: Equatable, Sendable {
        public var bundleID: String
        public var app: String
        /// How many came in, or nil when the app only shows a dot.
        public var count: Int?
        /// Who wrote and what they said, when Case can read it (Messages).
        public var sender: String?
        public var text: String?

        public init(bundleID: String, app: String, count: Int?, sender: String? = nil, text: String? = nil) {
            self.bundleID = bundleID
            self.app = app
            self.count = count
            self.sender = sender
            self.text = text
        }
    }

    private enum Showing: Equatable {
        case messages([Message])
        case saved([SavedFile])
        case removed
        case locked(String)
    }

    private static let listed = 3
    private static let late: TimeInterval = 10 * 60

    private var showing: Showing?
    private var messagesWaiting: [Message] = []
    private var savedWaiting: [SavedFile] = []
    private var lockedWaiting: [String] = []

    public init() {}

    public var isShowing: Bool { showing != nil }
    public var isEmpty: Bool { showing == nil && messagesWaiting.isEmpty && savedWaiting.isEmpty && lockedWaiting.isEmpty }

    /// The app the Open button opens: the only one in the notice.
    public var appToOpen: String? {
        guard case .messages(let messages) = showing, messages.count == 1 else { return nil }
        return messages[0].bundleID
    }

    public var lifetime: Duration? {
        switch showing {
        case .messages: .seconds(8)
        case .saved, .locked: .seconds(10)
        case .removed: .seconds(1.5)
        case nil: nil
        }
    }

    // MARK: News

    public mutating func saved(_ file: SavedFile) {
        if case .saved(let files) = showing {
            showing = .saved(files + [file])
        } else {
            savedWaiting.append(file)
        }
    }

    public mutating func message(_ message: Message) {
        if case .messages(let showing) = showing {
            self.showing = .messages(Self.adding(message, to: showing))
        } else {
            messagesWaiting = Self.adding(message, to: messagesWaiting)
        }
    }

    /// One entry per app: a second batch from the same app adds up, and the newest words win.
    private static func adding(_ message: Message, to list: [Message]) -> [Message] {
        guard let index = list.firstIndex(where: { $0.bundleID == message.bundleID }) else { return list + [message] }
        var list = list
        var merged = message
        if let earlier = list[index].count, let new = message.count { merged.count = earlier + new }
        else { merged.count = nil }
        if message.text == nil {
            merged.sender = list[index].sender
            merged.text = list[index].text
        }
        list[index] = merged
        return list
    }

    public mutating func locked(_ name: String) {
        lockedWaiting.append(name)
    }

    // MARK: Showing

    public mutating func showNext(isFree: Bool) -> Bool {
        guard showing == nil, isFree else { return false }
        if !messagesWaiting.isEmpty {
            showing = .messages(messagesWaiting)
            messagesWaiting = []
        } else if !savedWaiting.isEmpty {
            showing = .saved(savedWaiting)
            savedWaiting = []
        } else if !lockedWaiting.isEmpty {
            showing = .locked(lockedWaiting.removeFirst())
        }
        return showing != nil
    }

    public mutating func close() {
        showing = nil
    }

    public mutating func undo() -> [String] {
        guard case .saved(let files) = showing else { return [] }
        showing = .removed
        return files.map(\.file)
    }

    // MARK: Words

    public func notice(now: Date = .now) -> Notice? {
        switch showing {
        case nil:
            return nil
        case .removed:
            return Notice(.removed, title: "Removed from notes")
        case .messages(let messages) where messages.count == 1:
            let message = messages[0]
            if let sender = message.sender, let text = message.text {
                let more = message.count.map { $0 > 1 ? " · \($0) new" : "" } ?? ""
                return Notice(.message, title: sender, detail: "\(message.app)\(more) · \(text)")
            }
            return Notice(.message, title: message.app, detail: Self.new(message.count))
        case .messages(let messages):
            return Notice(.messages, title: "New messages", detail: Self.list(messages.map { "\($0.app) · \(Self.new($0.count))" }))
        case .locked(let name):
            return Notice(.problem, title: name, detail: "Locked with a password, so Case couldn't read it")
        case .saved(let files) where files.count == 1:
            let file = files[0]
            return Notice(.saved, title: file.title, detail: [file.label, file.amount, noted(file, now: now)].compactMap(\.self).joined(separator: " · "))
        case .saved(let files):
            return Notice(.saved, title: "\(files.count) files", detail: Self.list(files.map { [$0.title, $0.amount].compactMap(\.self).joined(separator: " · ") }))
        }
    }

    private func noted(_ file: SavedFile, now: Date) -> String {
        guard now.timeIntervalSince(file.arrived) > Self.late else { return "noted" }
        let ago = RelativeDateTimeFormatter()
        ago.unitsStyle = .short
        return "noted " + ago.localizedString(for: file.arrived, relativeTo: now)
    }

    private static func new(_ count: Int?) -> String {
        switch count {
        case nil: "New messages"
        case 1: "1 new message"
        case let count?: "\(count) new messages"
        }
    }

    private static func list(_ lines: [String]) -> String {
        guard lines.count > listed else { return lines.joined(separator: "\n") }
        return (lines.prefix(listed - 1) + ["and \(lines.count - listed + 1) more"]).joined(separator: "\n")
    }
}

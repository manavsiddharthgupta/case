import Foundation

/// Decides what the notch says about files Case read, and when. Notices are the least urgent thing in the
/// notch, so they wait while it's busy; saved files that pile up meanwhile, or arrive while one is showing,
/// become one notice.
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

    private enum Showing: Equatable {
        case saved([SavedFile])
        case removed
        case locked(String)
    }

    /// Lines a notice lists before "and N more"; with the title, that's all the card shows.
    private static let listed = 3
    /// Older than this, a saved notice says how long ago the file came in.
    private static let late: TimeInterval = 10 * 60

    private var showing: Showing?
    private var savedWaiting: [SavedFile] = []
    private var lockedWaiting: [String] = []

    public init() {}

    public var isShowing: Bool { showing != nil }
    public var isEmpty: Bool { showing == nil && savedWaiting.isEmpty && lockedWaiting.isEmpty }

    /// How long the showing notice stays before it closes by itself.
    public var lifetime: Duration? {
        switch showing {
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

    public mutating func locked(_ name: String) {
        lockedWaiting.append(name)
    }

    // MARK: Showing

    /// Brings out the next notice when the notch is free: saved files first, then locked ones.
    /// True when something new is showing.
    public mutating func showNext(isFree: Bool) -> Bool {
        guard showing == nil, isFree else { return false }
        if !savedWaiting.isEmpty {
            showing = .saved(savedWaiting)
            savedWaiting = []
        } else if !lockedWaiting.isEmpty {
            showing = .locked(lockedWaiting.removeFirst())
        }
        return showing != nil
    }

    /// Its time is up, Esc was pressed, or the user started something else. What was saved stays saved.
    public mutating func close() {
        showing = nil
    }

    /// Undo on a saved notice: the files to forget. The notice turns into "Removed from notes".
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

    private static func list(_ lines: [String]) -> String {
        guard lines.count > listed else { return lines.joined(separator: "\n") }
        return (lines.prefix(listed - 1) + ["and \(lines.count - listed + 1) more"]).joined(separator: "\n")
    }
}

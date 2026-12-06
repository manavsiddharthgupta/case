import AppKit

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

    public struct Screenshot: Equatable {
        public var picture: NSImage?
        public var copiedByCase: Bool
        public var clipboard: Int
        public var taken: Date

        public init(picture: NSImage?, copiedByCase: Bool, clipboard: Int, taken: Date = .now) {
            self.picture = picture
            self.copiedByCase = copiedByCase
            self.clipboard = clipboard
            self.taken = taken
        }
    }

    private enum Showing: Equatable {
        case saved([SavedFile])
        case removed
        case locked(String)
        case screenshot(Screenshot)
    }

    private static let listed = 3
    private static let late: TimeInterval = 10 * 60
    private static let screenshotWait: TimeInterval = 60

    private var showing: Showing?
    private var savedWaiting: [SavedFile] = []
    private var lockedWaiting: [String] = []
    private var screenshotWaiting: Screenshot?

    public init() {}

    public var isShowing: Bool { showing != nil }
    public var isEmpty: Bool { showing == nil && savedWaiting.isEmpty && lockedWaiting.isEmpty && screenshotWaiting == nil }

    public var lifetime: Duration? {
        switch showing {
        case .saved, .locked: .seconds(10)
        case .screenshot: .seconds(5)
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

    public mutating func screenshot(_ shot: Screenshot) {
        switch showing {
        case nil:
            screenshotWaiting = shot
            return
        case .saved(let files): savedWaiting.insert(contentsOf: files, at: 0)
        case .locked(let name): lockedWaiting.insert(name, at: 0)
        case .removed, .screenshot: break
        }
        showing = .screenshot(shot)
    }

    public mutating func clipboardChanged(to clipboard: Int, now: Date = .now) -> Bool {
        if let waiting = screenshotWaiting, waiting.clipboard != clipboard || now.timeIntervalSince(waiting.taken) > Self.screenshotWait {
            screenshotWaiting = nil
        }
        guard case .screenshot(let shot) = showing, shot.clipboard != clipboard else { return false }
        showing = nil
        return true
    }

    // MARK: Showing

    public mutating func showNext(isFree: Bool) -> Bool {
        guard showing == nil, isFree else { return false }
        if let shot = screenshotWaiting {
            showing = .screenshot(shot)
            screenshotWaiting = nil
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
        case .locked(let name):
            return Notice(.problem, title: name, detail: "Locked with a password, so Case couldn't read it")
        case .saved(let files) where files.count == 1:
            let file = files[0]
            return Notice(.saved, title: file.title, detail: [file.label, file.amount, noted(file, now: now)].compactMap(\.self).joined(separator: " · "))
        case .screenshot(let shot):
            return Notice(.copied, title: shot.copiedByCase ? "copied to your clipboard" : "on your clipboard",
                          detail: "Paste it anywhere with ⌘V", picture: shot.picture)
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

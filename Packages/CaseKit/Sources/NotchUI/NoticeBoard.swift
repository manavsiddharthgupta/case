import AppKit

public struct NoticeBoard {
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

    public struct Recording: Equatable {
        public var picture: NSImage?
        public var seconds: Int
        public var folder: URL

        public init(picture: NSImage?, seconds: Int, folder: URL) {
            self.picture = picture
            self.seconds = seconds
            self.folder = folder
        }

        var detail: String {
            let pattern: Duration.TimeFormatStyle.Pattern = seconds < 3600 ? .minuteSecond : .hourMinuteSecond
            let isDesktop = folder.standardizedFileURL.path == URL.desktopDirectory.standardizedFileURL.path
            return Duration.seconds(seconds).formatted(.time(pattern: pattern)) + " · " + (isDesktop ? "On your Desktop" : "In \(folder.lastPathComponent)")
        }
    }

    private enum Showing: Equatable {
        case screenshot(Screenshot)
        case recording(Recording)
    }

    private static let screenshotWait: TimeInterval = 60

    private var showing: Showing?
    private var screenshotWaiting: Screenshot?
    private var recordingsWaiting: [Recording] = []

    public init() {}

    public var isShowing: Bool { showing != nil }
    public var isEmpty: Bool {
        showing == nil && screenshotWaiting == nil && recordingsWaiting.isEmpty
    }

    public var lifetime: Duration? {
        switch showing {
        case .screenshot, .recording: .seconds(5)
        case nil: nil
        }
    }

    // MARK: News

    public mutating func screenshot(_ shot: Screenshot) {
        switch showing {
        case nil:
            screenshotWaiting = shot
            return
        case .recording(let recording): recordingsWaiting.insert(recording, at: 0)
        case .screenshot: break
        }
        showing = .screenshot(shot)
    }

    public mutating func recording(_ recording: Recording) {
        recordingsWaiting.append(recording)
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
        } else if !recordingsWaiting.isEmpty {
            showing = .recording(recordingsWaiting.removeFirst())
        }
        return showing != nil
    }

    public mutating func close() {
        showing = nil
    }

    // MARK: Words

    public func notice(now: Date = .now) -> Notice? {
        switch showing {
        case nil:
            return nil
        case .screenshot(let shot):
            return Notice(.copied, title: shot.copiedByCase ? "copied to your clipboard" : "on your clipboard",
                          detail: "Paste it anywhere with ⌘V", picture: shot.picture)
        case .recording(let recording):
            return Notice(.recorded, title: "saved", detail: recording.detail, picture: recording.picture)
        }
    }
}

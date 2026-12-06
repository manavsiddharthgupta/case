import Foundation
import Hands

public actor ScreenshotWatch {
    public private(set) var folder: URL?
    private var known: Set<UInt64> = []
    private var watch: FolderWatch?
    private let delay: TimeInterval
    private let onScreenshot: @Sendable (URL) -> Void

    public init(after delay: TimeInterval = 0.3, onScreenshot: @escaping @Sendable (URL) -> Void) {
        self.delay = delay
        self.onScreenshot = onScreenshot
    }

    public func follow(_ folder: URL) {
        guard folder != self.folder else { return }
        self.folder = folder
        known = Screenshots.finished(in: folder)
        watch = FolderWatch(folder, after: delay) { [weak self] in
            Task { await self?.look(in: folder) }
        }
    }

    func look(in folder: URL, now: Date = .now) {
        guard folder == self.folder else { return }
        let newest = Screenshots.newest(in: folder, besides: known, now: now)
        known = Screenshots.finished(in: folder)
        if let newest { onScreenshot(newest) }
    }
}

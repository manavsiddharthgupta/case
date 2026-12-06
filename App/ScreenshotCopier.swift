import AppKit
import Capture
import Foundation
import Hands
import NotchUI
import os

final class ScreenshotCopier {
    private static let log = Logger(subsystem: "com.manav.case", category: "screenshots")
    private static let tick = Duration.milliseconds(500)
    private static let folderCheckTicks = 60

    private let notices: Notices
    private let isReady: () -> Bool
    private let clipboard = Clipboard()
    private var watch: ScreenshotWatch?
    private var polling: Task<Void, Never>?

    init(notices: Notices, isReady: @escaping () -> Bool) {
        self.notices = notices
        self.isReady = isReady
    }

    func start() {
        guard polling == nil else { return }
        let watch = ScreenshotWatch { [weak self] url in
            Task { @MainActor in await self?.copy(url) }
        }
        self.watch = watch
        polling = Task { [weak self] in
            var ticks = 0
            while let self, !Task.isCancelled {
                if ticks % Self.folderCheckTicks == 0 { await watch.follow(Screenshots.folder()) }
                checkClipboard()
                ticks += 1
                try? await Task.sleep(for: Self.tick)
            }
        }
    }

    private func checkClipboard() {
        switch clipboard.check() {
        case .none:
            break
        case .changed(let count):
            notices.clipboardChanged(to: count)
        case .screenshot(let png, let count):
            guard isReady() else { return notices.clipboardChanged(to: count) }
            Task { show(await Screenshots.thumbnail(of: png), copiedByCase: false, clipboard: count) }
        }
    }

    private func copy(_ url: URL) async {
        guard isReady() else { return }
        async let image = Screenshots.image(of: url)
        async let thumbnail = Screenshots.thumbnail(of: url)
        guard let image = await image else { return Self.log.error("Couldn't read a new screenshot to copy it") }
        let picture = await thumbnail
        let count = clipboard.copy(image)
        show(picture, copiedByCase: true, clipboard: count)
    }

    private func show(_ picture: CGImage?, copiedByCase: Bool, clipboard count: Int) {
        guard clipboard.count == count else { return }
        let image = picture.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        notices.screenshot(NoticeBoard.Screenshot(picture: image, copiedByCase: copiedByCase, clipboard: count))
    }
}

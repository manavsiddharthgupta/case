import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Screenshots and screen recordings the user asks Case for. They're named like the ones ⌘⇧3 and ⌘⇧5 make and land in
/// the same folder, but Case leaves itself out of them, and a window is captured even when other windows cover it.
public enum ScreenCapture {
    public static let longestRecording = 120
    public static let defaultRecording = 15

    public enum Target: Sendable, Equatable {
        /// The whole screen the pointer is on
        case screen
        /// One app's front window
        case window(of: pid_t, named: String)
    }

    public enum CaptureError: LocalizedError {
        case noWindow(String)
        case failed

        public var errorDescription: String? {
            switch self {
            case .noWindow(let app): "\(app) has no window showing to capture."
            case .failed: "macOS couldn't make the capture."
            }
        }
    }

    // MARK: Screenshots

    @concurrent
    public static func screenshot(of target: Target, now: Date = .now) async throws -> URL {
        try checkAllowed()
        let filter = try await filter(for: target)
        let configuration = sized(SCStreamConfiguration(), to: filter)
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else {
            throw CaptureError.failed
        }
        let file = freeName(in: Screenshots.folder(), "Screenshot", at: now, type: "png")
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CaptureError.failed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.failed }
        return file
    }

    /// A smaller JPEG of a screenshot, for Claude to check it shows what was asked.
    @concurrent
    public static func preview(of file: URL, longestSide: Int = 1568) async -> Data? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Puts the screenshot on the clipboard too, as ⌘⌃⇧3 would, ready to paste.
    public static func copy(_ file: URL) async {
        guard let image = await Screenshots.image(of: file) else { return }
        await MainActor.run { _ = Clipboard().copy(image) }
    }

    // MARK: Recordings

    /// Records for `seconds` (at most two minutes). Esc ends it early, and what was recorded until then is kept.
    @concurrent
    public static func record(_ target: Target, seconds: Int, now: Date = .now) async throws -> (file: URL, seconds: Int) {
        try checkAllowed()
        let seconds = clampedLength(seconds)
        let filter = try await filter(for: target)
        let configuration = sized(SCStreamConfiguration(), to: filter)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.showsCursor = true
        configuration.capturesAudio = false

        let file = freeName(in: Screenshots.folder(), "Screen Recording", at: now, type: "mov")
        let output = SCRecordingOutputConfiguration()
        output.outputURL = file
        output.outputFileType = .mov
        output.videoCodecType = .h264
        let finished = Finished()
        let recording = SCRecordingOutput(configuration: output, delegate: finished)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addRecordingOutput(recording)
        try await stream.startCapture()

        let started = Date.now
        while Date.now.timeIntervalSince(started) < Double(seconds), (try? Control.checkNotStopped()) != nil {
            try? await Task.sleep(for: .milliseconds(150))
        }
        let length = Date.now.timeIntervalSince(started)
        try? await stream.stopCapture()
        guard await finished.wait(), FileManager.default.fileExists(atPath: file.path) else { throw CaptureError.failed }
        return (file, max(1, Int(length.rounded())))
    }

    /// Tells the recording apart from the stream ending: the file is only whole once the recorder says it finished.
    private final class Finished: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var result: Bool?
        private var waiting: CheckedContinuation<Bool, Never>?

        func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { finish(true) }
        func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) { finish(false) }

        func wait() async -> Bool {
            await withCheckedContinuation { continuation in
                lock.lock()
                if let result {
                    lock.unlock()
                    continuation.resume(returning: result)
                } else {
                    waiting = continuation
                    lock.unlock()
                }
            }
        }

        private func finish(_ ok: Bool) {
            lock.lock()
            guard result == nil else { return lock.unlock() }
            result = ok
            let continuation = waiting
            waiting = nil
            lock.unlock()
            continuation?.resume(returning: ok)
        }
    }

    static func clampedLength(_ seconds: Int) -> Int { min(max(seconds, 1), longestRecording) }

    // MARK: Helpers

    /// Named the way macOS names them, in the Mac's own time format, e.g. "Screenshot 2026-12-07 at 1.32.08 AM.png",
    /// with " (2)" if that's taken.
    static func freeName(in folder: URL, _ kind: String, at date: Date, type: String, locale: Locale = .current,
                         exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let time = DateFormatter()
        time.locale = locale
        time.dateFormat = DateFormatter.dateFormat(fromTemplate: "jmmss", options: 0, locale: locale) ?? "HH:mm:ss"
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        // Colons can't go in a file name, so macOS writes 1.32.08; and a narrow space before AM would read oddly
        let clock = time.string(from: date).replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: "\u{202F}", with: " ")
        let formatterDate = "\(day.string(from: date)) at \(clock)"
        let base = "\(kind) \(formatterDate)"
        var file = folder.appending(path: "\(base).\(type)")
        var copy = 2
        while exists(file) {
            file = folder.appending(path: "\(base) (\(copy)).\(type)")
            copy += 1
        }
        return file
    }

    private static func checkAllowed() throws {
        try Control.checkNotStopped()
        // Without permission macOS captures just the wallpaper, so say so instead
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw Control.LookError.notAllowed
        }
    }

    /// What to capture, leaving Case's own windows (the notch, the cursor) out of a whole-screen capture.
    private static func filter(for target: Target) async throws -> SCContentFilter {
        await MainActor.run { _ = NSApplication.shared }
        // Windows on other desktops too, so "record Chrome" works when Chrome isn't on this one
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        switch target {
        case .screen:
            let mouse = CGEvent(source: nil)?.location ?? .zero
            guard let display = content.displays.first(where: { $0.frame.contains(mouse) }) ?? content.displays.first else {
                throw CaptureError.failed
            }
            let case_ = content.applications.filter { $0.processID == getpid() }
            return SCContentFilter(display: display, excludingApplications: case_, exceptingWindows: [])
        case .window(let pid, let name):
            guard var window = pick(in: content, of: pid) else { throw CaptureError.noWindow(name) }
            // macOS can't capture a window on another desktop, so bring the app over first, as asking for it means wanting it
            if !window.isOnScreen {
                await MainActor.run { _ = NSRunningApplication(processIdentifier: pid)?.activate() }
                try? await Task.sleep(for: .milliseconds(700))
                let now = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let shown = pick(in: now, of: pid) else { throw CaptureError.noWindow(name) }
                window = shown
            }
            return SCContentFilter(desktopIndependentWindow: window)
        }
    }

    private static func pick(in content: SCShareableContent, of pid: pid_t) -> SCWindow? {
        let windows = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        let front = frontWindowID(of: pid).flatMap { id in windows.first { $0.windowID == id } }
        // ScreenCaptureKit doesn't list windows front to back, so without the window server's order take the biggest
        return front ?? windows.filter(isRealWindow).max { area($0.frame) < area($1.frame) }
    }

    /// The app's window nearest the front, in the window server's own front-to-back order. Apps like Chrome keep
    /// untitled helper windows (thin strips, popovers), so a visible, titled window of a real size wins; one on this
    /// desktop before one on another.
    private static func frontWindowID(of pid: pid_t) -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { info -> (id: CGWindowID, titled: Bool, onScreen: Bool)? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), isWindowSized(frame)
            else { return nil }
            let titled = !((info[kCGWindowName as String] as? String) ?? "").isEmpty
            return (id, titled, info[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
        return rank(windows)
    }

    /// The first of: titled and on screen, titled anywhere, on screen, anything. The list is front to back.
    static func rank(_ windows: [(id: CGWindowID, titled: Bool, onScreen: Bool)]) -> CGWindowID? {
        (windows.first { $0.titled && $0.onScreen } ?? windows.first(where: \.titled) ?? windows.first(where: \.onScreen)
            ?? windows.first)?.id
    }

    private static func isRealWindow(_ window: SCWindow) -> Bool { isWindowSized(window.frame) }

    static func isWindowSized(_ frame: CGRect) -> Bool { frame.width >= 240 && frame.height >= 200 }

    private static func area(_ frame: CGRect) -> CGFloat { frame.width * frame.height }

    /// Full resolution: the filter's own size and pixel scale. Working it out from the window and screen leaves a blank strip.
    private static func sized(_ configuration: SCStreamConfiguration, to filter: SCContentFilter) -> SCStreamConfiguration {
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        return configuration
    }
}

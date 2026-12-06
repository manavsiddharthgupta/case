import AppKit
import ImageIO
import ScreenCaptureKit
import Synchronization
import UniformTypeIdentifiers

public enum ScreenCapture {
    public static let longestRecording = 120
    public static let defaultRecording = 15

    public enum Target: Sendable {
        case screen
        case window(of: NSRunningApplication)
    }

    public enum CaptureError: LocalizedError {
        case noWindow(String)
        case cantSave
        case cantRecord

        public var errorDescription: String? {
            switch self {
            case .noWindow(let app): "\(app) has no window to capture."
            case .cantSave: "Case couldn't save the screenshot."
            case .cantRecord: "Case couldn't record the screen."
            }
        }
    }

    // MARK: Screenshots

    @concurrent
    public static func screenshot(of target: Target, in folder: URL = Screenshots.folder(), now: Date = .now) async throws -> URL {
        let filter = try await filter(for: target)
        let configuration = configuration(for: filter)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Control.checkNotStopped()
        return try save(image, to: freeName(in: folder, "Screenshot", at: now, type: "png"))
    }

    static func save(_ image: CGImage, to file: URL) throws -> URL {
        let unfinished = unfinished(file)
        do {
            guard let destination = CGImageDestinationCreateWithURL(unfinished as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw CaptureError.cantSave
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CaptureError.cantSave }
            Screenshots.add(Screenshots.mark, to: unfinished)
            try FileManager.default.moveItem(at: unfinished, to: file)
            return file
        } catch {
            try? FileManager.default.removeItem(at: unfinished)
            throw error
        }
    }

    // MARK: Recordings

    @concurrent
    public static func record(_ target: Target, seconds: Int, in folder: URL = Screenshots.folder(),
                              now: Date = .now) async throws -> (file: URL, seconds: Int) {
        let turn = Control.currentTurn
        let filter = try await filter(for: target)
        let configuration = configuration(for: filter)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)

        let file = freeName(in: folder, "Screen Recording", at: now, type: "mov")
        let output = SCRecordingOutputConfiguration()
        let unfinished = unfinished(file)
        output.outputURL = unfinished
        output.outputFileType = .mov
        output.videoCodecType = .h264
        let ending = Ending()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        defer { withExtendedLifetime(stream) {} }
        do {
            try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: ending))
            try await stream.startCapture()
            let clock = ContinuousClock()
            let start = clock.now
            let end = start + .seconds(clampedLength(seconds))
            while clock.now < end, ending.succeeded == nil, !Control.isOver(turn), !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let length = clock.now - start
            stop(stream)
            guard await ending.wait() else { throw CaptureError.cantRecord }
            Screenshots.add(Screenshots.recordingMark, to: unfinished)
            try FileManager.default.moveItem(at: unfinished, to: file)
            return (file, max(1, Int((length / .seconds(1)).rounded())))
        } catch {
            try? FileManager.default.removeItem(at: unfinished)
            throw error
        }
    }

    private static func stop(_ stream: SCStream) {
        stream.stopCapture { _ in }
    }

    private final class Ending: NSObject, SCRecordingOutputDelegate, Sendable {
        private let result = Mutex<Bool?>(nil)

        var succeeded: Bool? { result.withLock { $0 } }

        func wait() async -> Bool {
            await Task {
                for _ in 0 ..< 100 where succeeded == nil { try? await Task.sleep(for: .milliseconds(50)) }
                return succeeded ?? false
            }.value
        }

        func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { result.withLock { $0 = true } }
        func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) { result.withLock { $0 = false } }
    }

    static func clampedLength(_ seconds: Int) -> Int { min(max(seconds, 1), longestRecording) }

    // MARK: File names

    static func freeName(in folder: URL, _ kind: String, at date: Date, type: String, locale: Locale = .current,
                         exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let time = DateFormatter()
        time.locale = locale
        time.setLocalizedDateFormatFromTemplate("jmmss")
        let clock = time.string(from: date).replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: "\u{202F}", with: " ")
        let name = "\(kind) \(day.string(from: date)) at \(clock)"
        var file = folder.appending(path: "\(name).\(type)")
        var copy = 2
        while exists(file) {
            file = folder.appending(path: "\(name) (\(copy)).\(type)")
            copy += 1
        }
        return file
    }

    private static func unfinished(_ file: URL) -> URL {
        file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent)")
    }

    // MARK: What to capture

    private static func filter(for target: Target) async throws -> SCContentFilter {
        try Control.checkNotStopped()
        try Control.checkScreenAllowed()
        await MainActor.run { _ = NSApplication.shared }
        let filter = switch target {
        case .screen: try await screenWithoutCase()
        case .window(let app): SCContentFilter(desktopIndependentWindow: try await shownWindow(of: app))
        }
        try Control.checkNotStopped()
        return filter
    }

    private static func screenWithoutCase() async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let pointer = CGEvent(source: nil)?.location ?? .zero
        guard let display = content.displays.first(where: { $0.frame.contains(pointer) }) ?? content.displays.first else {
            throw SCStreamError(.noDisplayList)
        }
        let ownApp = content.applications.filter { $0.processID == getpid() }
        return SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
    }

    private static func shownWindow(of app: NSRunningApplication) async throws -> SCWindow {
        let noWindow = CaptureError.noWindow(app.localizedName ?? "The app")
        guard let window = try await frontWindow(of: app, onScreenOnly: false) else { throw noWindow }
        let stopsDrawingWhenCovered = await !Control.isFront(app) && Accessibility.isChromium(app)
        guard !window.isOnScreen || stopsDrawingWhenCovered else { return window }
        try await Control.bringForward(app)
        Control.unminimize(app)
        var last: SCWindow?
        for _ in 0 ..< 20 {
            let shown = try await frontWindow(of: app, onScreenOnly: true)
            if let shown, shown.windowID == last?.windowID, shown.frame == last?.frame { return shown }
            last = shown
            try await Task.sleep(for: .milliseconds(150))
        }
        guard let last else { throw noWindow }
        return last
    }

    private static func frontWindow(of app: NSRunningApplication, onScreenOnly: Bool) async throws -> SCWindow? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: onScreenOnly)
        let id = frontWindowID(of: app.processIdentifier, onScreenOnly: onScreenOnly)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { return nil }
        try Control.checkAllowed(app, window: window.title ?? "")
        return window
    }

    struct Candidate {
        let id: CGWindowID
        let isTitled: Bool
        let isOnScreen: Bool
        let size: CGSize

        var isWindow: Bool {
            isTitled ? size.width >= 100 && size.height >= 100 : size.width >= 240 && size.height >= 200
        }
    }

    private static func frontWindowID(of pid: pid_t, onScreenOnly: Bool) -> CGWindowID? {
        let options: CGWindowListOption = [onScreenOnly ? .optionOnScreenOnly : .optionAll, .excludeDesktopElements]
        let frontToBack = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return pick(from: frontToBack.compactMap { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  info[kCGWindowAlpha as String] as? Double ?? 1 > 0.1,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            let title = info[kCGWindowName as String] as? String ?? ""
            return Candidate(id: id, isTitled: !title.isEmpty, isOnScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false, size: frame.size)
        })
    }

    static func pick(from frontToBack: [Candidate]) -> CGWindowID? {
        let windows = frontToBack.filter(\.isWindow)
        let best = windows.first { $0.isTitled && $0.isOnScreen } ?? windows.first(where: \.isTitled) ?? windows.first(where: \.isOnScreen)
        return (best ?? windows.first)?.id
    }

    private static func configuration(for filter: SCContentFilter) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        return configuration
    }
}

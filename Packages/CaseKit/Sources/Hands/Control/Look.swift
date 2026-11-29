import AppKit
import ImageIO
import ScreenCaptureKit
import Synchronization
import UniformTypeIdentifiers

/// A picture of an app's window, for what its text can't tell: images, charts, layout, colours. Only that window is
/// captured, never the rest of the screen, and the picture is never saved.
extension Control {
    public struct Picture: Sendable {
        public static let type = "image/jpeg"
        public let data: Data
        /// Its size in pixels. Claude's positions in the picture are in these.
        public let width: Int
        public let height: Int
    }

    public enum LookError: LocalizedError {
        case notAllowed
        case cantCapture(String)

        public var errorDescription: String? {
            switch self {
            case .notAllowed:
                "Case isn't allowed to see the screen yet. The user can turn on Case in System Settings › Privacy & "
                    + "Security › Screen & System Audio Recording."
            case .cantCapture(let app): "Case couldn't take a picture of \(app)'s window."
            }
        }
    }

    /// Pictures stay within what every Claude model takes without shrinking them itself, so a position Claude
    /// gives in the picture is a position Case knows.
    static let longestSide = 1568.0
    static let mostPixels = 1_150_000.0

    /// macOS is asked for Screen Recording once a launch; after that, Case only says it isn't allowed.
    private static let askedForScreen = Atomic<Bool>(false)

    /// A picture of the app's front window. A Mac app is drawn even behind other windows; Chrome and apps built
    /// like it stop drawing a covered window, and no app is drawn on another Space, so those are brought forward.
    @concurrent
    public static func look(at app: NSRunningApplication) async throws -> Picture {
        try checkNotStopped()
        let window = try await shownWindow(of: app)
        try checkAllowed(app, window: window.title)
        try checkScreenAllowed()
        if try await needsFront(app, window: window.element) { try await bringForward(app) }
        // Screen capture needs the window server connection an app sets up. Case has one; a test runner may not yet.
        await MainActor.run { _ = NSApplication.shared }
        let cantCapture = LookError.cantCapture(app.localizedName ?? "the app")
        guard let captured = try await shareableWindow(of: app, at: window.element) else { throw cantCapture }
        let scale = pictureScale(for: captured.frame.size)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((captured.frame.width * scale).rounded())
        configuration.height = Int((captured.frame.height * scale).rounded())
        configuration.showsCursor = false
        // Screen capture's own errors mean nothing to Claude.
        let filter = SCContentFilter(desktopIndependentWindow: captured)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
              let data = jpeg(image)
        else { throw cantCapture }
        return Picture(data: data, width: image.width, height: image.height)
    }

    /// How much to shrink a window of this size, in points, for its picture: never larger than the window itself.
    static func pictureScale(for size: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return 1 }
        return min(1, longestSide / max(size.width, size.height), (mostPixels / (size.width * size.height)).squareRoot())
    }

    // MARK: Helpers

    /// Whether the window has to come forward to be drawn as it is now.
    private static func needsFront(_ app: NSRunningApplication, window: AXUIElement) async throws -> Bool {
        guard await !isFront(app) else { return false }
        if Accessibility.isChromium(app) { return true }
        return try await shareableWindow(of: app, at: window)?.isOnScreen != true
    }

    /// Asking macOS puts Case in the list in System Settings, where the user turns it on.
    private static func checkScreenAllowed() throws {
        guard !CGPreflightScreenCaptureAccess() else { return }
        if askedForScreen.exchange(true, ordering: .relaxed) == false { CGRequestScreenCaptureAccess() }
        throw LookError.notAllowed
    }

    /// The window as screen capture knows it: the app's window where Accessibility says its front window is, or
    /// else its biggest one showing.
    private static func shareableWindow(of app: NSRunningApplication, at element: AXUIElement) async throws -> SCWindow? {
        let frame = Accessibility.attributes(of: element).frame
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let windows = content.windows.filter { $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer == 0 }
        let isSame = { (other: CGRect) in
            abs(other.minX - frame.minX) < 2 && abs(other.minY - frame.minY) < 2
                && abs(other.width - frame.width) < 2 && abs(other.height - frame.height) < 2
        }
        let area = { (window: SCWindow) in window.frame.width * window.frame.height }
        return windows.first { isSame($0.frame) } ?? windows.filter(\.isOnScreen).max { area($0) < area($1) }
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

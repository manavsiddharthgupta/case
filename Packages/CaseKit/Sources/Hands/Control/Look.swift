import AppKit
import CoreText
import ImageIO
import ScreenCaptureKit
import Synchronization
import UniformTypeIdentifiers

extension Control {
    public struct Picture: Sendable {
        public static let type = "image/jpeg"
        public let data: Data
        public let width: Int
        public let height: Int
        public let numbers: Int
        var area: CGRect = .zero
    }

    public enum LookError: LocalizedError {
        case notAllowed
        case cantCapture(String)

        public var errorDescription: String? {
            switch self {
            case .notAllowed:
                "Case isn't allowed to see the screen yet. The user can turn on Case in System Settings › Privacy & "
                    + "Security › Screen & System Audio Recording, then quit and reopen Case: macOS only lets it see the "
                    + "screen after that."
            case .cantCapture(let app): "Case couldn't take a picture of \(app)'s window."
            }
        }
    }

    static let longestSide = 1568.0
    static let mostPixels = 1_150_000.0

    private static let askedForScreen = Atomic<Bool>(false)

    @concurrent
    public static func look(at app: NSRunningApplication) async throws -> Picture {
        try checkNotStopped()
        let window = try await shownWindow(of: app)
        try checkAllowed(app, window: window.title)
        try checkScreenAllowed()
        if try await needsFront(app, window: window.element) { try await bringForward(app) }
        let cantCapture = LookError.cantCapture(app.localizedName ?? "the app")
        guard let shot = try await capture(window.element, of: app) else { throw cantCapture }
        let tags = tags(for: window.element, in: shot.area, scale: shot.scale)
        let image = tags.isEmpty ? shot.image : drawing(tags, on: shot.image) ?? shot.image
        guard let data = jpeg(image) else { throw cantCapture }
        remember(Shot(app: app.processIdentifier, window: window.element, windowFrame: Accessibility.attributes(of: window.element).frame,
                      area: shot.area, scale: shot.scale, size: CGSize(width: image.width, height: image.height)))
        return Picture(data: data, width: image.width, height: image.height, numbers: tags.count, area: shot.area)
    }

    private static func capture(_ window: AXUIElement, of app: NSRunningApplication) async throws -> (image: CGImage, area: CGRect, scale: Double)? {
        await MainActor.run { _ = NSApplication.shared }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let main = shareableWindow(of: app, at: window, in: content),
              let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: main.frame.midX, y: main.frame.midY)) })
        else { return nil }
        let parts = [main] + attached(to: main, of: app, in: content)
        let area = parts.map(\.frame).reduce(main.frame) { $0.union($1) }.intersection(display.frame)
        let scale = pictureScale(for: area.size)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        configuration.width = Int((area.width * scale).rounded(.down))
        configuration.height = Int((area.height * scale).rounded(.down))
        configuration.showsCursor = false
        let filter = SCContentFilter(display: display, including: parts)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else {
            return nil
        }
        return (image, area, scale)
    }

    static func pictureScale(for size: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return 1 }
        return min(1, longestSide / max(size.width, size.height), (mostPixels / (size.width * size.height)).squareRoot())
    }

    // MARK: Numbers

    struct Tag {
        let number: Int
        let at: CGPoint
    }

    private enum Label {
        static let colour = CGColor(red: 1, green: 0.72, blue: 0.1, alpha: 1)
        static let digits = CGColor(gray: 0, alpha: 1)
        static let fontSize = 11.0
        static let height = 14.0
        static let padding = 3.0
    }

    private static func tags(for window: AXUIElement, in area: CGRect, scale: Double) -> [Tag] {
        listedControls(in: window).compactMap { number, control in
            let frame = Accessibility.attributes(of: control.element).frame
            guard !isOutOfView(frame), area.intersects(frame) else { return nil }
            return Tag(number: number, at: CGPoint(x: (frame.minX - area.minX) * scale, y: (frame.minY - area.minY) * scale))
        }
    }

    static func drawing(_ tags: [Tag], on image: CGImage) -> CGImage? {
        let width = Double(image.width), height = Double(image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, Label.fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font as Any,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        for tag in tags {
            let digits = CTLineCreateWithAttributedString(NSAttributedString(string: "\(tag.number)", attributes: attributes))
            let size = CGSize(width: CTLineGetTypographicBounds(digits, nil, nil, nil) + 2 * Label.padding, height: Label.height)
            let left = min(max(tag.at.x, 0), width - size.width)
            let top = min(max(tag.at.y, 0), height - size.height)
            let label = CGRect(origin: CGPoint(x: left, y: height - top - size.height), size: size)
            context.setFillColor(Label.colour)
            context.addPath(CGPath(roundedRect: label, cornerWidth: Label.padding, cornerHeight: Label.padding, transform: nil))
            context.fillPath()
            context.setFillColor(Label.digits)
            context.textPosition = CGPoint(x: label.minX + Label.padding, y: label.minY + Label.padding + 0.5)
            CTLineDraw(digits, context)
        }
        return context.makeImage()
    }

    // MARK: Helpers

    private static func needsFront(_ app: NSRunningApplication, window: AXUIElement) async throws -> Bool {
        guard await !isFront(app) else { return false }
        if Accessibility.isChromium(app) { return true }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        return shareableWindow(of: app, at: window, in: content)?.isOnScreen != true
    }

    private static func checkScreenAllowed() throws {
        guard !CGPreflightScreenCaptureAccess() else { return }
        if askedForScreen.exchange(true, ordering: .relaxed) == false { CGRequestScreenCaptureAccess() }
        throw LookError.notAllowed
    }

    private static func shareableWindow(of app: NSRunningApplication, at element: AXUIElement, in content: SCShareableContent) -> SCWindow? {
        let frame = Accessibility.attributes(of: element).frame
        let windows = content.windows.filter { $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer == 0 }
        let area = { (window: SCWindow) in window.frame.width * window.frame.height }
        return windows.first { isSameFrame($0.frame, frame) } ?? windows.filter(\.isOnScreen).max { area($0) < area($1) }
    }

    private static func attached(to window: SCWindow, of app: NSRunningApplication, in content: SCShareableContent) -> [SCWindow] {
        let realWindows: [AXUIElement] = Accessibility.value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
        let realFrames = realWindows.map { Accessibility.attributes(of: $0).frame }
        return content.windows.filter { other in
            let isUntitled = other.title?.isEmpty ?? true
            let isRealWindow = realFrames.contains { isSameFrame($0, other.frame) }
            return other.owningApplication?.processID == app.processIdentifier && other.windowID != window.windowID
                && other.isOnScreen && other.frame.intersects(window.frame) && isUntitled && !isRealWindow
        }
    }

    static func isSameFrame(_ one: CGRect, _ other: CGRect) -> Bool {
        abs(one.minX - other.minX) < 2 && abs(one.minY - other.minY) < 2
            && abs(one.width - other.width) < 2 && abs(one.height - other.height) < 2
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

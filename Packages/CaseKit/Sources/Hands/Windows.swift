import AppKit
import ApplicationServices

/// Moves, resizes and full-screens other apps' windows through Accessibility.
///
/// Apps' own Window menus act on their *key* window and grey out while it's full screen, while the app
/// isn't in front, or while a helper window has focus (like Meet's "sharing your screen" bar in Chrome).
/// Setting a window's frame and its AXFullScreen attribute works on the window itself in all of those cases.
public enum Windows {
    public enum Place: String, CaseIterable, Sendable {
        case left, right, top, bottom
        case topLeft = "top_left", topRight = "top_right", bottomLeft = "bottom_left", bottomRight = "bottom_right"
        case leftThird = "left_third", middleThird = "middle_third", rightThird = "right_third"
        case leftTwoThirds = "left_two_thirds", rightTwoThirds = "right_two_thirds"
        case fill, center
        case fullScreen = "full_screen"

        /// Where the window goes in `area` (top-left origin, like Accessibility). `size` is its size now, for center.
        public func frame(in area: CGRect, size: CGSize) -> CGRect {
            let x = area.minX, y = area.minY, w = area.width, h = area.height
            func part(_ left: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                CGRect(x: x + w * left, y: y + h * top, width: w * width, height: h * height).integral
            }
            return switch self {
            case .left: part(0, 0, 1 / 2, 1)
            case .right: part(1 / 2, 0, 1 / 2, 1)
            case .top: part(0, 0, 1, 1 / 2)
            case .bottom: part(0, 1 / 2, 1, 1 / 2)
            case .topLeft: part(0, 0, 1 / 2, 1 / 2)
            case .topRight: part(1 / 2, 0, 1 / 2, 1 / 2)
            case .bottomLeft: part(0, 1 / 2, 1 / 2, 1 / 2)
            case .bottomRight: part(1 / 2, 1 / 2, 1 / 2, 1 / 2)
            case .leftThird: part(0, 0, 1 / 3, 1)
            case .middleThird: part(1 / 3, 0, 1 / 3, 1)
            case .rightThird: part(2 / 3, 0, 1 / 3, 1)
            case .leftTwoThirds: part(0, 0, 2 / 3, 1)
            case .rightTwoThirds: part(1 / 3, 0, 2 / 3, 1)
            case .fill, .fullScreen: area.integral
            case .center:
                CGRect(x: (area.midX - min(size.width, w) / 2).rounded(), y: (area.midY - min(size.height, h) / 2).rounded(),
                       width: min(size.width, w).rounded(), height: min(size.height, h).rounded())
            }
        }
    }

    public struct Request: Sendable {
        public var app: NSRunningApplication
        public var window: String?
        public var place: Place

        public init(app: NSRunningApplication, window: String? = nil, place: Place) {
            self.app = app
            self.window = window
            self.place = place
        }
    }

    public enum WindowError: LocalizedError {
        case noWindow(String)
        case onlyDialog(String)
        case noScreen(String, known: [String])

        public var errorDescription: String? {
            switch self {
            case .noWindow(let app): "\(app) has no window open. Open one first, like with File > New Window."
            case .onlyDialog(let app): "\(app) is only showing an Open or Save dialog. Choose a file or close it first."
            case .noScreen(let name, let known): "There's no screen called \(name). The screens are: \(known.joined(separator: ", "))."
            }
        }
    }

    /// Places every window on one screen, the first in the list ending up in front, and says what happened to each.
    @concurrent
    public static func place(_ requests: [Request], on screenName: String? = nil) async throws -> [String] {
        try Control.checkNotStopped()
        try await Control.waitForUserPause(pointing: true)
        var used: [AXUIElement] = []
        var targets: [Target] = []
        var leftFullScreen: [AXUIElement] = []
        for request in requests {
            let name = request.app.localizedName ?? "The app"
            if request.app.isHidden { _ = await MainActor.run { request.app.unhide() } }
            guard let window = try await findWindow(of: request.app, titled: request.window, skipping: used) else {
                throw hasFileDialog(request.app) ? WindowError.onlyDialog(name) : WindowError.noWindow(name)
            }
            try Control.checkAllowed(request.app, window: Accessibility.value(window, kAXTitleAttribute) ?? "")
            used.append(window)
            if Accessibility.value(window, kAXMinimizedAttribute) == true {
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            // Out of full screen now, while its desktop is showing: a full-screen window ignores new frames, and
            // the next app's window may be on another desktop that Case has to switch to.
            if request.place != .fullScreen, isFullScreen(window) {
                setFullScreen(window, false)
                await waitUntilSettled([window]) { !isFullScreen($0) }
                leftFullScreen.append(window)
            }
            targets.append(Target(name: name, app: request.app, window: window, place: request.place))
        }

        let frames = targets.compactMap { frame(of: $0.window) }
        // NSScreen's visible frames leave out each screen's menu bar only once AppKit is running.
        let area = try await MainActor.run {
            _ = NSApplication.shared
            return try Screens.area(named: screenName, windows: frames)
        }

        var said: [String] = []
        for target in targets where target.place != .fullScreen {
            try Control.checkNotStopped()
            said.append(await move(target, in: area, leftFullScreen: leftFullScreen.contains { CFEqual($0, target.window) }))
        }
        let entering = targets.filter { $0.place == .fullScreen }
        for target in entering where !isFullScreen(target.window) {
            try await moveToScreen(target, area: area)
            // Apps ignore full screen for a window that isn't in front.
            AXUIElementPerformAction(target.window, kAXRaiseAction as CFString)
            let pid = target.app.processIdentifier
            _ = await MainActor.run { NSRunningApplication(processIdentifier: pid)?.activate() }
            try await Task.sleep(for: .milliseconds(300))
            setFullScreen(target.window, true)
        }
        if !entering.isEmpty { await waitUntilSettled(entering.map(\.window)) { isFullScreen($0) } }
        for target in entering {
            said.append(isFullScreen(target.window) ? "\(target.name) is full screen."
                : "\(target.name) wouldn't go full screen: its window may not allow it.")
        }

        // Front to back: bring the last listed forward first, so the first ends up on top.
        for target in targets.reversed() {
            AXUIElementPerformAction(target.window, kAXRaiseAction as CFString)
            let pid = target.app.processIdentifier
            _ = await MainActor.run { NSRunningApplication(processIdentifier: pid)?.activate() }
            try? await Task.sleep(for: .milliseconds(entering.isEmpty ? 150 : 700))
        }
        if entering.isEmpty {
            try? await Task.sleep(for: .milliseconds(300))
            let apart = targets.filter { !isShowing($0) }.map(\.name)
            if !apart.isEmpty, targets.count > 1 {
                said.append("\(list(apart)) \(apart.count == 1 ? "is" : "are") on another desktop, so they can't be seen side by side. "
                    + "Case can't move windows between desktops: the user can drag it over in Mission Control (⌃↑).")
            }
            if Screens.stageManagerIsOn {
                said.append("Stage Manager is on, which can keep windows from sharing the screen; turning it off in Control Centre helps.")
            }
        }
        return said
    }

    // MARK: Moving

    struct Target {
        var name: String
        var app: NSRunningApplication
        var window: AXUIElement
        var place: Place
    }

    private static func move(_ target: Target, in area: CGRect, leftFullScreen: Bool) async -> String {
        let window = target.window
        guard isSettable(window, kAXPositionAttribute) else { return "\(target.name)'s window can't be moved." }
        let resizable = isSettable(window, kAXSizeAttribute)
        // A window still animating (just out of full screen, just shown) takes the frame and then drops it.
        await waitUntilSettled([window]) { _ in true }
        let wanted = target.place.frame(in: area, size: frame(of: window)?.size ?? area.size)
        var got = wanted
        for _ in 0 ..< 2 {
            // Size first so it fits, then position (a window crossing to another screen keeps its old size),
            // then size again in case the first try was limited by the screen it was on.
            if resizable { set(window, size: wanted.size) }
            set(window, position: wanted.origin)
            if resizable { set(window, size: wanted.size) }
            await waitUntilSettled([window]) { _ in true }
            got = frame(of: window) ?? wanted
            if matches(got, wanted) { break }
        }
        let out = leftFullScreen ? " It was full screen, so Case took it out of that first." : ""
        return describe(target.name, target.place, wanted: wanted, got: got, resizable: resizable) + out
    }

    private static func matches(_ got: CGRect, _ wanted: CGRect) -> Bool {
        abs(got.minX - wanted.minX) <= 4 && abs(got.minY - wanted.minY) <= 4
            && abs(got.width - wanted.width) <= 4 && abs(got.height - wanted.height) <= 4
    }

    static func describe(_ name: String, _ place: Place, wanted: CGRect, got: CGRect, resizable: Bool) -> String {
        let placed = "\(name) is \(spoken(place))."
        let close = abs(got.minX - wanted.minX) <= 4 && abs(got.minY - wanted.minY) <= 4
        if matches(got, wanted) { return placed }
        if !resizable { return placed + " Its window can't be resized, so it kept its size of \(Int(got.width))×\(Int(got.height))." }
        if got.width > wanted.width + 4 || got.height > wanted.height + 4 {
            return placed + " It won't get smaller than \(Int(got.width))×\(Int(got.height)), so it overlaps whatever is next to it."
        }
        if !close { return "\(name) moved, but not all the way to the \(spoken(place)): it may be limited by its screen or the app." }
        return placed + " It came out \(Int(got.width))×\(Int(got.height)) instead of \(Int(wanted.width))×\(Int(wanted.height))."
    }

    static func spoken(_ place: Place) -> String {
        switch place {
        case .fill: "filling the screen"
        case .center: "in the middle of the screen"
        case .fullScreen: "full screen"
        default: "on the " + place.rawValue.replacingOccurrences(of: "_", with: " ")
        }
    }

    private static func moveToScreen(_ target: Target, area: CGRect) async throws {
        // Full screen opens on the screen the window is on, so bring it to the chosen one first.
        guard let now = frame(of: target.window), !area.contains(CGPoint(x: now.midX, y: now.midY)) else { return }
        _ = await move(Target(name: target.name, app: target.app, window: target.window, place: .center), in: area, leftFullScreen: false)
        try await Task.sleep(for: .milliseconds(200))
    }

    // MARK: Which window

    /// Accessibility only lists windows on the desktop being shown, so a window in its own full-screen desktop or
    /// on another desktop isn't found until the app is brought forward and macOS switches there. Some apps also show
    /// no window until they're in front, like one opened in the background or sitting in the Dock.
    private static func findWindow(of app: NSRunningApplication, titled title: String?, skipping used: [AXUIElement]) async throws -> AXUIElement? {
        if let window = pickWindow(of: app, titled: title, skipping: used) { return window }
        let pid = app.processIdentifier
        _ = await MainActor.run { NSRunningApplication(processIdentifier: pid)?.activate() }
        for _ in 0 ..< 30 {
            try await Task.sleep(for: .milliseconds(100))
            if let window = pickWindow(of: app, titled: title, skipping: used) { return window }
        }
        return nil
    }

    private static func pickWindow(of app: NSRunningApplication, titled title: String?, skipping used: [AXUIElement]) -> AXUIElement? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        let all: [AXUIElement] = Accessibility.value(root, kAXWindowsAttribute) ?? []
        let fresh = all.filter { window in !used.contains { CFEqual($0, window) } }
        let windows = fresh.filter { Accessibility.value($0, kAXSubroleAttribute) == kAXStandardWindowSubrole as String && !isFileDialog($0) }
        if let title = title?.lowercased(), !title.isEmpty {
            return windows.first { (Accessibility.value($0, kAXTitleAttribute) as String?)?.lowercased().contains(title) == true }
        }
        // The window the user works in, not a toolbar, a sharing bar or a picture-in-picture.
        let main: AXUIElement? = Accessibility.value(root, kAXMainWindowAttribute)
        let focused: AXUIElement? = Accessibility.value(root, kAXFocusedWindowAttribute)
        for candidate in [main, focused].compactMap(\.self) where windows.contains(where: { CFEqual($0, candidate) }) {
            return candidate
        }
        return windows.max { area(of: $0) < area(of: $1) }
    }

    /// Open and Save dialogs call themselves standard windows, and become the app's main window while they're up.
    static func isFileDialog(_ window: AXUIElement) -> Bool {
        isFileDialog(identifier: Accessibility.value(window, kAXIdentifierAttribute))
    }

    static func isFileDialog(identifier: String?) -> Bool {
        ["open-panel", "save-panel"].contains(identifier ?? "")
    }

    private static func hasFileDialog(_ app: NSRunningApplication) -> Bool {
        let windows: [AXUIElement] = Accessibility.value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
        return windows.contains(where: isFileDialog)
    }

    private static func area(of window: AXUIElement) -> CGFloat {
        frame(of: window).map { $0.width * $0.height } ?? 0
    }

    // MARK: Attributes

    static func frame(of window: AXUIElement) -> CGRect? {
        guard let position: AXValue = Accessibility.value(window, kAXPositionAttribute),
              let size: AXValue = Accessibility.value(window, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position, .cgPoint, &origin)
        AXValueGetValue(size, .cgSize, &extent)
        return CGRect(origin: origin, size: extent)
    }

    private static func set(_ window: AXUIElement, position: CGPoint) {
        var point = position
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) }
    }

    private static func set(_ window: AXUIElement, size: CGSize) {
        var extent = size
        if let value = AXValueCreate(.cgSize, &extent) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
    }

    private static let fullScreenAttribute = "AXFullScreen"

    static func isFullScreen(_ window: AXUIElement) -> Bool {
        Accessibility.value(window, fullScreenAttribute) == true
    }

    private static func setFullScreen(_ window: AXUIElement, _ on: Bool) {
        AXUIElementSetAttributeValue(window, fullScreenAttribute as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    }

    private static func isSettable(_ window: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(window, attribute as CFString, &settable) == .success && settable.boolValue
    }

    /// Waits for full screen to change and the animation to finish: the frame stops changing.
    private static func waitUntilSettled(_ windows: [AXUIElement], until done: (AXUIElement) -> Bool) async {
        var last: [CGRect?] = []
        var still = 0
        for _ in 0 ..< 40 {
            try? await Task.sleep(for: .milliseconds(100))
            let frames = windows.map(frame(of:))
            still = frames == last ? still + 1 : 0
            last = frames
            if windows.allSatisfy(done), still >= 2 { return }
        }
    }

    /// Whether the window is on the desktop being shown, judged by the window server's list of what's on screen.
    private static func isShowing(_ target: Target) -> Bool {
        guard let wanted = frame(of: target.window) else { return true }
        let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return shown.contains { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == target.app.processIdentifier,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return abs(frame.minX - wanted.minX) < 8 && abs(frame.minY - wanted.minY) < 8
        }
    }

    private static func list(_ names: [String]) -> String {
        names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

/// Screens in Accessibility's coordinates: origin at the top left of the main screen, y going down.
public enum Screens {
    @MainActor
    static func area(named name: String?, windows: [CGRect]) throws -> CGRect {
        let screens = NSScreen.screens
        if let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            guard let screen = pick(name, from: screens.map(Info.init)) else { throw Windows.WindowError.noScreen(name, known: names()) }
            return screen.area
        }
        let all = screens.map(Info.init)
        // One window stays on its own screen; several go to the screen the user is pointing at.
        if windows.count == 1, let window = windows.first,
           let own = all.first(where: { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) }) {
            return own.area
        }
        let pointer = topLeft(NSEvent.mouseLocation)
        return (all.first { $0.frame.contains(pointer) } ?? all.first)?.area ?? .zero
    }

    struct Info {
        var name: String
        var isBuiltIn: Bool
        var frame: CGRect
        var area: CGRect

        @MainActor init(_ screen: NSScreen) {
            name = screen.localizedName
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            isBuiltIn = CGDisplayIsBuiltin(id) != 0
            frame = Screens.topLeft(screen.frame)
            area = Screens.topLeft(screen.visibleFrame)
        }

        init(name: String, isBuiltIn: Bool, frame: CGRect, area: CGRect) {
            self.name = name
            self.isBuiltIn = isBuiltIn
            self.frame = frame
            self.area = area
        }
    }

    static func pick(_ name: String, from screens: [Info]) -> Info? {
        let wanted = name.lowercased()
        if let exact = screens.first(where: { $0.name.lowercased().contains(wanted) }) { return exact }
        let builtIn = ["laptop", "built-in", "builtin", "internal", "macbook", "main"]
        if builtIn.contains(where: wanted.contains) { return screens.first(where: \.isBuiltIn) ?? screens.first }
        if ["external", "monitor", "other", "second", "display"].contains(where: wanted.contains) {
            return screens.first { !$0.isBuiltIn } ?? screens.dropFirst().first
        }
        return nil
    }

    @MainActor
    static func names() -> [String] {
        NSScreen.screens.map { Info($0) }.map { $0.isBuiltIn ? "\($0.name) (the laptop's)" : $0.name }
    }

    /// AppKit counts y up from the bottom of the main screen; Accessibility counts it down from the top.
    @MainActor
    static func topLeft(_ rect: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    @MainActor
    static func topLeft(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
    }

    static var stageManagerIsOn: Bool {
        UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") ?? false
    }
}

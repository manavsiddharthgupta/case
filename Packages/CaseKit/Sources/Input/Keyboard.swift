import AppKit

/// Watches the keyboard system-wide: ⌥⌘ alone as the hotkey, and Esc. Needs Accessibility.
public final class Keyboard {
    public var onHotkey: (HotkeyGesture.Action) -> Void = { _ in }
    public var onEscape: () -> Bool = { false }
    /// Only heard while a Case window has focus, so Return never reaches Case from another app.
    public var onReturn: () -> Bool = { false }

    private static let hotkey: NSEvent.ModifierFlags = [.option, .command]
    private static let escape: UInt16 = 53
    private static let returnKeys: Set<UInt16> = [36, 76]

    private var gesture = HotkeyGesture()
    private var holdTimer: Task<Void, Never>?
    private var monitors: [Any] = []

    public init() {}

    public static var isAllowed: Bool { AXIsProcessTrusted() }

    public static func askForAccess() {
        _ = AXIsProcessTrusted()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Call again once Accessibility is allowed; monitors added before that hear nothing.
    public func start() {
        stop()
        let events: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in _ = self?.handle(event, isOurs: false) },
            NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
                self?.handle(event, isOurs: true) == true ? nil : event
            },
        ].compactMap(\.self)
    }

    public func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// True when the event was used up and shouldn't reach the window.
    private func handle(_ event: NSEvent, isOurs: Bool) -> Bool {
        guard event.type == .flagsChanged else {
            report(gesture.otherInput())
            guard event.type == .keyDown else { return false }
            if event.keyCode == Self.escape { return onEscape() }
            return isOurs && Self.returnKeys.contains(event.keyCode) && onReturn()
        }
        let flags = event.modifierFlags.intersection([.option, .command, .shift, .control])
        holdTimer?.cancel()
        report(gesture.modifiersChanged(hotkeyDown: flags.isSuperset(of: Self.hotkey), extra: flags != Self.hotkey))
        if gesture.isWaitingForHold {
            holdTimer = Task {
                try? await Task.sleep(for: HotkeyGesture.holdDelay)
                if !Task.isCancelled { report(gesture.holdDelayPassed()) }
            }
        }
        return false
    }

    private func report(_ action: HotkeyGesture.Action?) {
        if let action { onHotkey(action) }
    }
}

import AppKit
import Carbon.HIToolbox

public final class Keyboard {
    public var onHotkey: (_ action: HotkeyGesture.Action, _ at: Double) -> Void = { _, _ in }
    public var onEscape: () -> Bool = { false }
    public var onReturn: () -> Bool = { false }

    private static let hotkey: NSEvent.ModifierFlags = [.option, .command]
    private static let escape: UInt16 = 53
    private static let returnKeys: Set<UInt16> = [36, 76]

    private var gesture = HotkeyGesture()
    private var holdTimer: Task<Void, Never>?
    private var pressedAt = 0.0
    private var monitors: [Any] = []
    private let escapeKey = EscapeKey()

    public var claimsEscape: Bool {
        get { escapeKey.isClaimed }
        set { escapeKey.claim(newValue) }
    }

    public init() {
        escapeKey.onPress = { [weak self] in
            guard let self else { return }
            report(gesture.otherInput(), at: hostSeconds())
            _ = onEscape()
        }
    }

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

    private func handle(_ event: NSEvent, isOurs: Bool) -> Bool {
        guard event.type == .flagsChanged else {
            report(gesture.otherInput(), at: event.timestamp)
            guard event.type == .keyDown else { return false }
            if event.keyCode == Self.escape { return isOurs && !escapeKey.isClaimed && onEscape() }
            return isOurs && Self.returnKeys.contains(event.keyCode) && onReturn()
        }
        let flags = event.modifierFlags.intersection([.option, .command, .shift, .control])
        holdTimer?.cancel()
        let waiting = gesture.isWaitingForHold
        report(gesture.modifiersChanged(hotkeyDown: flags.isSuperset(of: Self.hotkey), extra: flags != Self.hotkey), at: event.timestamp)
        if gesture.isWaitingForHold {
            if !waiting { pressedAt = event.timestamp }
            holdTimer = Task {
                try? await Task.sleep(for: HotkeyGesture.holdDelay)
                if !Task.isCancelled { report(gesture.holdDelayPassed(), at: pressedAt) }
            }
        }
        return false
    }

    private func report(_ action: HotkeyGesture.Action?, at time: Double) {
        if let action { onHotkey(action, time) }
    }
}

private final class EscapeKey {
    var onPress: () -> Void = {}
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private nonisolated static let id = EventHotKeyID(signature: 0x4341_5345, id: 1)

    var isClaimed: Bool { hotKey != nil }

    func claim(_ wanted: Bool) {
        guard wanted != isClaimed else { return }
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
            return
        }
        installHandler()
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(UInt32(kVK_Escape), 0, Self.id, GetApplicationEventTarget(), 0, &ref) == noErr { hotKey = ref }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), escapeHandler, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    fileprivate func pressed() { onPress() }

    fileprivate nonisolated static func isOurs(_ event: EventRef?) -> Bool {
        var pressed = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
        return pressed.signature == id.signature && pressed.id == id.id
    }
}

private let escapeHandler: EventHandlerUPP = { _, event, key in
    guard let key, EscapeKey.isOurs(event) else { return OSStatus(eventNotHandledErr) }
    let address = UInt(bitPattern: key)
    MainActor.assumeIsolated {
        Unmanaged<EscapeKey>.fromOpaque(UnsafeRawPointer(bitPattern: address)!).takeUnretainedValue().pressed()
    }
    return noErr
}

import AppKit
import Carbon.HIToolbox

public final class Keyboard {
    public var onHotkey: (_ action: HotkeyGesture.Action, _ at: Double) -> Void = { _, _ in }
    public var onEscape: () -> Bool = { false }
    public var onUpArrow: () -> Bool = { false }
    public var onReturn: () -> Bool = { false }

    private static let hotkey: NSEvent.ModifierFlags = [.option, .command]
    private static let escape: UInt16 = 53
    private static let returnKeys: Set<UInt16> = [36, 76]

    private var gesture = HotkeyGesture()
    private var holdTimer: Task<Void, Never>?
    private var pressedAt = 0.0
    private var monitors: [Any] = []
    private let escapeKey = ClaimedKey(code: kVK_Escape, id: 1)
    private let upArrowKey = ClaimedKey(code: kVK_UpArrow, id: 2)

    public var claimsEscape: Bool {
        get { escapeKey.isClaimed }
        set { escapeKey.claim(newValue) }
    }

    public var claimsUpArrow: Bool {
        get { upArrowKey.isClaimed }
        set { upArrowKey.claim(newValue) }
    }

    public init() {
        escapeKey.onPress = { [weak self] in self?.pressed { $0.onEscape() } }
        upArrowKey.onPress = { [weak self] in self?.pressed { $0.onUpArrow() } }
    }

    private func pressed(_ handle: (Keyboard) -> Bool) {
        report(gesture.otherInput(), at: hostSeconds())
        _ = handle(self)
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

private final class ClaimedKey {
    var onPress: () -> Void = {}
    private let code: Int
    private let id: EventHotKeyID
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(code: Int, id: UInt32) {
        self.code = code
        self.id = EventHotKeyID(signature: 0x4341_5345, id: id)
    }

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
        if RegisterEventHotKey(UInt32(code), 0, id, GetApplicationEventTarget(), 0, &ref) == noErr { hotKey = ref }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), claimedKeyHandler, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    fileprivate func pressed() { onPress() }

    fileprivate nonisolated static func pressedID(_ event: EventRef?) -> EventHotKeyID {
        var pressed = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
        return pressed
    }

    fileprivate func matches(_ pressed: EventHotKeyID) -> Bool {
        pressed.signature == id.signature && pressed.id == id.id
    }
}

private let claimedKeyHandler: EventHandlerUPP = { _, event, key in
    guard let key else { return OSStatus(eventNotHandledErr) }
    let address = UInt(bitPattern: key)
    let pressed = ClaimedKey.pressedID(event)
    return MainActor.assumeIsolated {
        let claimed = Unmanaged<ClaimedKey>.fromOpaque(UnsafeRawPointer(bitPattern: address)!).takeUnretainedValue()
        guard claimed.matches(pressed) else { return OSStatus(eventNotHandledErr) }
        claimed.pressed()
        return noErr
    }
}

import AppKit
import Carbon.HIToolbox
import Synchronization

/// Key presses sent to one app only, so the user can keep typing in another. Each press carries exactly the
/// modifiers asked for: whatever the user is holding down (like ⌥⌘ after talking to Case) never mixes in.
enum Keys {
    /// Time between key presses. Fast enough to feel quick, slow enough for pages that react to each key.
    private static let gap = Duration.milliseconds(25)

    /// Types text character by character. Stops between characters when the user presses Esc.
    static func type(_ text: String, to app: pid_t) async throws {
        let layout = await Key.layout()
        for character in text {
            try Control.checkNotStopped()
            post(layout[character] ?? 0, flags: [], text: String(character), to: app)
            try await Task.sleep(for: gap)
        }
    }

    static func press(_ combo: KeyCombo, to app: pid_t) async throws {
        try Control.checkNotStopped()
        let character = combo.key.count == 1 ? combo.key.first : nil
        let code = if let character { await Key.layout()[character] } else { Key.special[combo.key] }
        guard let code else { throw KeyCombo.Unknown(key: combo.key) }
        post(code, flags: combo.flags, text: character.map(String.init), to: app)
        try await Task.sleep(for: gap)
    }

    private static func post(_ code: CGKeyCode, flags: CGEventFlags, text: String?, to app: pid_t) {
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown) else { continue }
            event.flags = flags
            if let text {
                var units = Array(text.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            }
            event.postToPid(app)
        }
    }
}

enum Key {
    /// Keys that type no character. Their codes are the same on every keyboard.
    static let special: [String: CGKeyCode] = [
        "return": 36, "tab": 48, "space": 49, "delete": 51, "forwarddelete": 117, "escape": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
    ]
    static let aliases = ["enter": "return", "esc": "escape", "backspace": "delete"]

    /// Which key types each character on the user's keyboard. Letters move between layouts: on a French keyboard
    /// the key that types "a" on an American one types "q", so ⌘A sent by its American code would quit the app.
    @MainActor
    static func layout() -> [Character: CGKeyCode] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var codes: [Character: CGKeyCode] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in 0 ..< 128 where !special.values.contains(CGKeyCode(code)) {
                var deadKeys: UInt32 = 0, length = 0, units = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, units.count, &length, &units)
                guard status == noErr, length == 1, let character = String(utf16CodeUnits: units, count: 1).first else { continue }
                if codes[character] == nil { codes[character] = CGKeyCode(code) }
            }
        }
        return codes
    }
}

/// One key with its modifiers, from text like "cmd+shift+s" or "return".
public struct KeyCombo: Equatable, Sendable {
    struct Unknown: LocalizedError {
        let key: String
        var errorDescription: String? { "This keyboard has no \u{201C}\(key)\u{201D} key." }
    }

    let flags: CGEventFlags
    /// The key on its own, like "return" or "s".
    public let key: String
    /// Modifiers in the Mac's own order (⌃⌥⇧⌘): "ctrl", "option", "shift", "cmd".
    public let modifiers: [String]

    private static let modifierFlags: [(names: Set<String>, name: String, flag: CGEventFlags)] = [
        (["ctrl", "control", "⌃"], "ctrl", .maskControl),
        (["option", "opt", "alt", "⌥"], "option", .maskAlternate),
        (["shift", "⇧"], "shift", .maskShift),
        (["cmd", "command", "⌘"], "cmd", .maskCommand),
    ]

    /// Nil for anything that isn't a named key or a single character.
    public init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        // "cmd++" is the plus key.
        if parts.count >= 2, parts.suffix(2) == ["", ""] { parts.removeLast(2); parts.append("+") }
        guard let last = parts.last else { return nil }
        let key = Key.aliases[last] ?? last
        guard Key.special[key] != nil || key.count == 1 && key.first.map({ !$0.isWhitespace }) == true else { return nil }
        var flags = CGEventFlags(), modifiers: [String] = []
        for part in parts.dropLast() {
            guard let modifier = Self.modifierFlags.first(where: { $0.names.contains(part) }) else { return nil }
            flags.insert(modifier.flag)
            modifiers.append(modifier.name)
        }
        self.flags = flags
        self.key = key
        self.modifiers = Self.modifierFlags.map(\.name).filter(modifiers.contains)
    }

    /// "shift+cmd+s", the same however it was written.
    public var description: String { (modifiers + [key]).joined(separator: "+") }
}

extension Control {
    public enum Stopped: LocalizedError {
        case byUser

        public var errorDescription: String? { "The user pressed Esc, so Case stopped." }
    }

    private static let stopped = Atomic<Bool>(false)

    /// Esc: whatever Case is doing in an app stops before its next key press or step.
    public static func stop() { stopped.store(true, ordering: .relaxed) }

    /// A new question: Case may act again.
    public static func resume() { stopped.store(false, ordering: .relaxed) }

    static func checkNotStopped() throws {
        if stopped.load(ordering: .relaxed) { throw Stopped.byUser }
    }
}

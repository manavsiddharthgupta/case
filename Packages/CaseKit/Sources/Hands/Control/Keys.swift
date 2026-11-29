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
            // A capital is typed on its letter's key, so pages that watch which key was pressed see the right one.
            let code = layout[character] ?? character.lowercased().first.flatMap { layout[$0] } ?? 0
            post(code, flags: [], text: String(character), to: app)
            try await Task.sleep(for: gap)
        }
    }

    static func press(_ combo: KeyCombo, to app: pid_t) async throws {
        try Control.checkNotStopped()
        let character = combo.key.count == 1 ? combo.key.first : nil
        let code = if let character { await Key.layout()[character] } else { Key.special[combo.key] }
        guard let code else { throw KeyCombo.Unknown(key: combo.key) }
        // The character goes with the press, and apps type it whatever the modifiers say, so with shift alone it's
        // the shifted one: shift+c types "C", and shift+1 "!" on an American keyboard.
        var text = character.map(String.init)
        if character != nil, combo.flags == .maskShift, let shifted = await Key.character(of: code, shift: true) {
            text = String(shifted)
        }
        post(code, flags: combo.flags, text: text, to: app)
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
        var codes: [Character: CGKeyCode] = [:]
        withKeyboard { keyboard in
            for code in 0 ..< 128 where !special.values.contains(CGKeyCode(code)) {
                guard let character = translate(CGKeyCode(code), shift: false, on: keyboard) else { continue }
                if codes[character] == nil { codes[character] = CGKeyCode(code) }
            }
        }
        return codes
    }

    /// What a key types on the user's keyboard, with shift or without.
    @MainActor
    static func character(of code: CGKeyCode, shift: Bool) -> Character? {
        var found: Character?
        withKeyboard { found = translate(code, shift: shift, on: $0) }
        return found
    }

    /// The user's keyboard layout, for as long as `body` runs.
    @MainActor
    private static func withKeyboard(_ body: (UnsafePointer<UCKeyboardLayout>) -> Void) {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        data.withUnsafeBytes { bytes in
            guard let keyboard = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            body(keyboard)
        }
    }

    private static func translate(_ code: CGKeyCode, shift: Bool, on keyboard: UnsafePointer<UCKeyboardLayout>) -> Character? {
        var deadKeys: UInt32 = 0, length = 0, units = [UniChar](repeating: 0, count: 4)
        // Modifiers go in as Carbon's, shifted down a byte.
        let modifiers = shift ? UInt32(shiftKey >> 8) & 0xFF : 0
        let status = UCKeyTranslate(keyboard, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, units.count, &length, &units)
        guard status == noErr, length == 1 else { return nil }
        return String(utf16CodeUnits: units, count: 1).first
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
        // A capital letter on its own is shift and that letter, as a person types it. With other modifiers it's
        // the shortcut as usual: "cmd+S" is ⌘S, not ⇧⌘S.
        if text.count == 1, let letter = text.first, letter.isLetter, letter.isUppercase, let combo = KeyCombo("shift+" + text.lowercased()) {
            self = combo
            return
        }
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

    /// Esc: whatever Case is doing in an app stops before its next key press or step, and its cursor goes.
    public static func stop() {
        stopped.store(true, ordering: .relaxed)
        hideCursor()
    }

    /// A new question: Case may act again.
    public static func resume() { stopped.store(false, ordering: .relaxed) }

    static func checkNotStopped() throws {
        if stopped.load(ordering: .relaxed) { throw Stopped.byUser }
    }
}

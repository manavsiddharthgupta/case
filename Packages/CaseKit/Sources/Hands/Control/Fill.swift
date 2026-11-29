import AppKit
import ApplicationServices

public enum FillError: LocalizedError {
    case notAField(String, kind: Control.Kind)
    case notADate(String)
    case noSuchOption(String, options: [String])
    case notFocused(String)

    public var errorDescription: String? {
        switch self {
        case .notAField(let label, let kind): "\(label) is a \(kind); use click for it."
        case .notADate(let value): "\(value) isn't a date like 1995-04-12."
        case .noSuchOption(let option, let options) where !options.isEmpty:
            "The dropdown has no option \u{201C}\(option)\u{201D}. Its options: " + options.prefix(30).joined(separator: ", ")
                + (options.count > 30 ? ", …" : "") + "."
        case .noSuchOption(let option, _):
            "The dropdown has no option \u{201C}\(option)\u{201D}. Use the option's name as it's written."
        case .notFocused(let label):
            "Case couldn't put the cursor in \(label), so it typed nothing. Click it, then type with press_keys text."
        }
    }
}

extension Control {
    /// Puts a value in a field the way that field takes it, and returns what the field shows afterwards:
    /// - text: set directly, or typed key by key when the page ignores that;
    /// - a dropdown: in a Mac app, the option pressed in its menu; on a web page, typed by name, the way a person
    ///   picks one from the keyboard (web menus can't be reached);
    /// - a date ("1995-04-12"): set whole in a Mac app; on a web page, typed box by box in the field's order.
    @concurrent
    public static func fill(_ value: String, into number: Int) async throws -> String {
        try checkNotStopped()
        let control = try find(number)
        let frame = try await bringIntoView(control)
        try await pointCursor(at: control.element)
        let name = control.label.isEmpty ? "that field" : control.label
        switch control.kind {
        case .textField, .textBox: return try await fillText(value, control, at: frame, name: name)
        case .dropdown: return try await choose(value, control)
        case .date: return try await fillDate(value, control)
        default: throw FillError.notAField(name, kind: control.kind)
        }
    }

    // MARK: Kinds

    private static func fillText(_ text: String, _ control: Listed, at frame: CGRect, name: String) async throws -> String {
        guard !Accessibility.attributes(of: control.element).isSecure else { throw ScreenError.cantType("a password field") }
        let app = try owner(of: control.element)
        // Some pages swap a field for a new one in the same spot once it has focus, like Wikipedia's search box,
        // so what it shows is read from whichever is there now.
        let field = { current(control.element, at: frame, in: app) }
        let shown = { field().flatMap { Accessibility.value($0, kAXValueAttribute) as String? } }
        AXUIElementSetAttributeValue(control.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let set = AXUIElementSetAttributeValue(control.element, kAXValueAttribute as CFString, text as CFString) == .success
        if set, let shown = await settled(shown, matching: { sameText($0, text) }) { return shown }
        // Some fields only take what arrives as typing: select what's there and type over it.
        guard let target = field() else { throw ScreenError.staleControl }
        let typing = try await focus(target, name: name, at: frame)
        let length = (Accessibility.value(typing.field, kAXValueAttribute) as String?)?.utf16.count ?? 0
        var all = CFRange(location: 0, length: length)
        if let range = AXValueCreate(.cfRange, &all) {
            AXUIElementSetAttributeValue(typing.field, kAXSelectedTextRangeAttribute as CFString, range)
        }
        try await Keys.type(text, to: typing.app)
        guard let shown = await settled(shown, matching: { sameText($0, text) }) else { throw ScreenError.cantType(name) }
        return shown
    }

    private static func choose(_ option: String, _ control: Listed) async throws -> String {
        let wanted = option.trimmingCharacters(in: .whitespaces)
        let matches = { (name: String) in name.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if let shown: String = Accessibility.value(control.element, kAXValueAttribute), matches(shown) { return shown }
        if isOnWebPage(control.element) {
            // A web dropdown that has focus jumps to the option whose name is typed, without opening its menu.
            let app = try await focus(control.element, name: control.label).app
            try await Keys.type(wanted, to: app)
            if let shown = await settled(control.element, matching: matches) { return shown }
            throw FillError.noSuchOption(option, options: [])
        }
        // A Mac app's dropdown lists its options in its menu once it's open.
        guard AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success,
              let menu = await openMenu(of: control.element)
        else { throw ScreenError.cantClick(control.label) }
        let items = Accessibility.children(menu)
        let names = items.map { Accessibility.value($0, kAXTitleAttribute) ?? "" }
        guard let index = names.firstIndex(where: matches) else {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            throw FillError.noSuchOption(option, options: names.filter { !$0.isEmpty })
        }
        AXUIElementPerformAction(items[index], kAXPressAction as CFString)
        guard let shown = await settled(control.element, matching: matches) else { throw ScreenError.cantClick(names[index]) }
        // The menu takes a moment to close; until it has, the dropdown can't be opened again.
        for _ in 0 ..< 10 where menuShowing(in: control.element) != nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return shown
    }

    /// The menu a Mac dropdown shows once pressed.
    private static func openMenu(of dropdown: AXUIElement) async -> AXUIElement? {
        for _ in 0 ..< 10 {
            if let menu = menuShowing(in: dropdown) { return menu }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private static func menuShowing(in dropdown: AXUIElement) -> AXUIElement? {
        Accessibility.children(dropdown).first { Accessibility.value($0, kAXRoleAttribute) == kAXMenuRole as String }
    }

    private static func fillDate(_ value: String, _ control: Listed) async throws -> String {
        guard let (year, month, day) = Self.date(value) else { throw FillError.notADate(value) }
        let wantedDay = DateParts.written(year: year, month: month, day: day)
        if Accessibility.value(control.element, kAXRoleAttribute) == nativeDate {
            // Midday, so the day stays the same in any time zone the picker works in.
            let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day, hour: 12).date
            guard let date, AXUIElementSetAttributeValue(control.element, kAXValueAttribute as CFString, date as CFDate) == .success,
                  let shown = await settled({ nativeDay(of: control.element) }, matching: { $0 == wantedDay })
            else { throw ScreenError.cantType(control.label) }
            return shown
        }
        let parts = DateParts(in: control.element)
        guard let first = parts.boxes.first, parts.boxes.count == 3 else { throw ScreenError.cantType(control.label) }
        // Typing into the first box moves on to the next by itself once it's full.
        let app = try await focus(first.element, name: control.label).app
        let digits = DateParts.digits(year: year, month: month, day: day, order: parts.boxes.map(\.part))
        try await Keys.type(digits, to: app)
        guard let shown = await settled({ DateParts(in: control.element).shown }, matching: { $0 == wantedDay }) else {
            throw ScreenError.cantType(control.label)
        }
        return shown
    }

    // MARK: Helpers

    /// "1995-04-12" as numbers; nothing for a day that doesn't exist.
    static func date(_ text: String) -> (year: Int, month: Int, day: Int)? {
        guard let match = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(\d{4})-(\d{1,2})-(\d{1,2})/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
              DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day).isValidDate
        else { return nil }
        return (year, month, day)
    }

    /// What the field shows once it matches, waiting up to a second: apps take a moment to report a change.
    private static func settled(_ element: AXUIElement, matching: (String) -> Bool) async -> String? {
        await settled({ Accessibility.value(element, kAXValueAttribute) }, matching: matching)
    }

    private static func settled(_ read: () -> String?, matching: (String) -> Bool) async -> String? {
        for _ in 0 ..< 10 {
            if let shown = read(), matching(shown) { return shown }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Puts the cursor in a field and makes sure it's there before anything is typed: keys that land elsewhere on
    /// a page can be shortcuts, like "e" archiving an email. Returns the app to send the keys to, and the field
    /// that has the cursor: with a frame, a new one the page swapped in for it in the same spot counts.
    private static func focus(_ element: AXUIElement, name: String, at frame: CGRect? = nil) async throws
        -> (app: pid_t, field: AXUIElement)
    {
        let app = try owner(of: element)
        // Web pages take keys only while their app is in front.
        if isOnWebPage(element), let running = NSRunningApplication(processIdentifier: app) {
            try await bringForward(running)
        }
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        for _ in 0 ..< 10 {
            if let focused: AXUIElement = Accessibility.value(AXUIElementCreateApplication(app), kAXFocusedUIElementAttribute),
               CFEqual(focused, element) { return (app, element) }
            if let frame, let field = current(element, at: frame, in: app), !CFEqual(field, element) { return (app, field) }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw FillError.notFocused(name.isEmpty ? "that field" : name)
    }

    /// The field, or the new one a page put in its place: some pages swap a field for a new one in the same spot
    /// once it has focus. Nothing when it's gone with nothing in its place.
    private static func current(_ element: AXUIElement, at frame: CGRect, in app: pid_t) -> AXUIElement? {
        Accessibility.value(element, kAXRoleAttribute) as String? != nil ? element : replacement(at: frame, in: app)
    }

    /// What has the cursor on a web page, when it's a field that isn't a password and sits where a removed field
    /// was: the page's new one in its place.
    static func replacement(at frame: CGRect, in app: pid_t) -> AXUIElement? {
        guard !isOutOfView(frame),
              let focused: AXUIElement = Accessibility.value(AXUIElementCreateApplication(app), kAXFocusedUIElementAttribute)
        else { return nil }
        let info = Accessibility.attributes(of: focused)
        guard focus(of: focused, info) != .other, info.frame.intersects(frame), isOnWebPage(focused) else { return nil }
        return focused
    }

    static func owner(of element: AXUIElement) throws -> pid_t {
        var app: pid_t = 0
        guard AXUIElementGetPid(element, &app) == .success else { throw ScreenError.staleControl }
        return app
    }
}

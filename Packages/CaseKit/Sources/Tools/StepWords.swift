import CaseCore
import Foundation
import Hands

// How a step reads once it's done, for the answer's line per app: "Searched “Mysuru train”", or "searched 3 times" for
// several alike. Step labels, how it reads while it runs, are in Toolbox.label.
extension Toolbox {
    // The app a step worked in. Steps on the screen are in the app they name, or, left out, the app in front when they
    // start (frontApp); a step with no app shows as "Your Mac".
    public static func app(for name: String, input: JSON = [:], frontApp: String? = nil) -> String? {
        if actsOnScreen(name) { return (input["app"]?.string ?? frontApp).map(shownName) }
        return switch name {
        case "Agent": helperName(input)
        case "WebSearch", "WebFetch": "Web"
        case "whatsapp_read", "whatsapp_send": "WhatsApp"
        case "messages_read", "messages_send": "Messages"
        case "browser_tabs", "browser_open": "Chrome"
        case "notes_search", "notes_add", "notes_remove", "notes_move", "notes_day", "projects_create", "projects_rename", "projects_delete": "Notes"
        case "reminders_add", "reminders_list", "reminders_finish": "Reminders"
        case "meetings_find", "meetings_read": "Meetings"
        case "files_find", "files_open", "files_read": "Files"
        case "apps_open", "apps_quit": input["name"]?.string.map(shownName)
        default: nil
        }
    }

    // What a helper's line is called: Research, or Computer for the one that uses apps.
    static func helperName(_ input: JSON) -> String {
        switch input["subagent_type"]?.string {
        case Toolbox.research.name: "Research"
        case Toolbox.computer.name: "Computer"
        default: "Helper"
        }
    }

    // The sites a step reads directly, like the page a helper fetched.
    public static func sites(for name: String, input: JSON) -> [String]? {
        guard name == "WebFetch", let host = input["url"]?.string.flatMap({ URL(string: $0)?.host() }) else { return nil }
        return [host.hasPrefix("www.") ? String(host.dropFirst(4)) : host]
    }

    static func actsOnScreen(_ name: String) -> Bool {
        ["screen_controls", "screen_look", "screen_click", "screen_fill", "screen_keys", "screen_menu", "screen_scroll", "screen_read", "capture_screenshot", "capture_recording"].contains(name)
    }

    // One name per app, so its steps share a line: "Google Chrome" and "chrome" are both Chrome.
    static func shownName(_ app: String) -> String {
        let app = app.trimmingCharacters(in: .whitespacesAndNewlines)
        return app.lowercased().contains("chrome") ? "Chrome" : app
    }

    // A step saved before steps had their app, done-words or count gets what it's missing when its chat opens again.
    public static func filled(_ step: Step) -> Step {
        var step = step
        step.inner = step.inner?.map(filled)
        guard !step.name.isEmpty, step.name != "approval" else { return step }
        step.app = step.app ?? app(for: step.name, input: step.input)
        step.summary = step.summary ?? summary(for: step.name, input: step.input)
        step.count = step.count ?? count(for: step.name)
        return step
    }

    // Nil for a tool Case doesn't know, like one from an older Case: its own label says it better.
    public static func summary(for name: String, input: JSON) -> String? {
        let app = input["name"]?.string ?? "the app"
        let file = input["path"]?.string.map { URL(filePath: $0).lastPathComponent } ?? "the file"
        return switch name {
        case "WebSearch": input["query"]?.string.map { "Searched \u{201C}\($0)\u{201D}" } ?? "Searched the web"
        case "WebFetch": "Read " + (sites(for: name, input: input)?.first ?? "a page")
        case "Agent": input["description"]?.string ?? "Worked on it"
        case "mac_info": "Checked your Mac"
        case "apps_open": "Opened \(app)"
        case "apps_quit": "Quit \(app)"
        case "browser_open": "Opened \(input["url"]?.string.flatMap { URL(string: $0)?.host() } ?? "the link")"
        case "files_find": findSummary(input)
        case "files_open": "Opened \(file)"
        case "files_read": "Read \(file)"
        // The group's line names the app already, so the step needn't.
        case "screen_read": input["app"] == nil ? "Read your screen" : "Read the page"
        case "browser_tabs": tabsSummary(input)
        case "messages_read": input["person"]?.string.map { "Read messages with \($0)" } ?? "Read your messages"
        case "messages_send": "Sent to \(input["to"]?.string ?? "them")"
        case "whatsapp_read": input["person"]?.string.map { "Read WhatsApp with \(WhatsAppNames.shown($0))" } ?? "Read your WhatsApp"
        case "whatsapp_send": "Sent to \(input["to"]?.string.map(WhatsAppNames.shown) ?? "them")"
        case "screen_controls", "screen_look": input["app"] == nil ? "Looked at your screen" : "Looked at the window"
        case "capture_screenshot": "Took a screenshot of " + CaptureTools.label(input)
        case "capture_recording": "Recorded " + CaptureTools.label(input)
        case "screen_click": controlLabel(input).map { "Clicked \($0)" } ?? "Clicked"
        case "screen_fill": fillSummary(input)
        case "screen_keys": input["text"] != nil && input["keys"] == nil ? "Typed" : "Pressed " + KeysLabel.spoken(input["keys"]?.string ?? "keys")
        case "screen_menu": menuSummary(input)
        case "screen_scroll": scrollSummary(input)
        case "notes_add": "Saved a note"
        case "notes_remove": "Removed a note"
        case "projects_create": input["name"]?.string.map { "Made the project \($0)" } ?? "Made a project"
        case "projects_rename": input["to"]?.string.map { "Renamed the project to \($0)" } ?? "Renamed a project"
        case "projects_delete": input["name"]?.string.map { "Deleted the project \($0)" } ?? "Deleted a project"
        case "notes_move": "Moved notes"
        case "notes_search": "Searched your notes"
        case "notes_day": "Read your notes"
        case "reminders_add": "Set a reminder"
        case "reminders_list": "Checked your reminders"
        case "reminders_finish": "Updated a reminder"
        case "meetings_find": "Looked through your meetings"
        case "meetings_read": "Read a meeting's notes"
        default: nil
        }
    }

    // How steps of one kind are counted on a line of several: "2 searches", "read 3 chats, sent 1 message".
    public static func count(for name: String) -> Step.Count {
        switch name {
        case "WebSearch", "files_find", "notes_search": Step.Count(one: "%d search", many: "%d searches")
        case "files_read": Step.Count(one: "read %d file", many: "read %d files")
        case "screen_read", "WebFetch": Step.Count(one: "read %d page", many: "read %d pages")
        case "messages_read", "whatsapp_read": Step.Count(one: "read %d chat", many: "read %d chats")
        case "messages_send", "whatsapp_send": Step.Count(one: "sent %d message", many: "sent %d messages", failed: "%d didn't send")
        case "screen_click": Step.Count(one: "%d click", many: "%d clicks")
        case "screen_fill", "screen_keys": Step.Count(one: "typed in %d place", many: "typed in %d places")
        case "screen_scroll": Step.Count(one: "scrolled %d time", many: "scrolled %d times")
        case "notes_add": Step.Count(one: "saved %d note", many: "saved %d notes")
        case "reminders_add": Step.Count(one: "set %d reminder", many: "set %d reminders")
        case "meetings_read": Step.Count(one: "read %d meeting", many: "read %d meetings")
        case "browser_open": Step.Count(one: "opened %d page", many: "opened %d pages")
        case "apps_open": Step.Count(one: "opened %d app", many: "opened %d apps")
        case "files_open": Step.Count(one: "opened %d file", many: "opened %d files")
        default: Step.Count(one: "%d step", many: "%d steps")
        }
    }

    // Something a step made that's worth seeing in the answer: the reminder it set or the note it saved.
    public static func card(for name: String, input: JSON, calendar: Calendar = .current) -> Step.Card? {
        guard let text = input["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        switch name {
        case "reminders_add":
            let due = input["at"]?.string.flatMap { ReminderTools.time($0, calendar: calendar) }
            let when = due?.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day()
                .month(.abbreviated).hour().minute())
            return Step.Card(.reminder, title: text, detail: when ?? "Reminders")
        case "notes_add":
            return Step.Card(.note, title: text, detail: input["project"]?.string ?? "Notes")
        default:
            return nil
        }
    }

    private static func findSummary(_ input: JSON) -> String {
        if let words = input["words"]?.string?.trimmingCharacters(in: .whitespaces), !words.isEmpty { return "Searched for \u{201C}\(words)\u{201D}" }
        if let folder = input["folder"]?.string { return "Looked in \(URL(filePath: folder).lastPathComponent)" }
        return "Searched your files"
    }

    private static func menuSummary(_ input: JSON) -> String {
        let path = ControlTools.menuPath(input["path"]?.string ?? "")
        return path.isEmpty ? "Looked at the menus" : "Used " + Control.written(path)
    }

    private static func scrollSummary(_ input: JSON) -> String {
        switch input["direction"]?.string.flatMap(Control.ScrollDirection.init) {
        case .top: "Scrolled to the top"
        case .bottom: "Scrolled to the bottom"
        case .up: "Scrolled up"
        case .down, nil: "Scrolled down"
        }
    }

    private static func tabsSummary(_ input: JSON) -> String {
        let count = input["tabs"]?.array?.count ?? 0
        return switch input["action"]?.string {
        case "show": "Switched tabs"
        case "close": count > 1 ? "Closed \(count) tabs" : "Closed a tab"
        default: "Looked at your tabs"
        }
    }

    private static func fillSummary(_ input: JSON) -> String {
        let label = controlLabel(input)
        return switch input["number"]?.int.flatMap(Control.kind(of:)) {
        case .dropdown: "Chose " + (input["value"]?.string ?? label ?? "an option")
        case .date: "Set " + (label ?? "the date")
        default: label.map { "Typed in \($0)" } ?? "Typed"
        }
    }
}

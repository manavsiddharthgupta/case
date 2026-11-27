import Brain
import CaseCore
import Foundation
import Hands
import Notes
import Reminders

/// Reminders: plain ones go to Apple's Reminders; smart ones, which wait for something on the Mac, stay in Case.
enum ReminderTools {
    static func all(book: ReminderBook?, confirm: @escaping Confirm) -> [Tool] {
        [add, list(book), finish(book, confirm: confirm)] + (book.map { [addSmart($0)] } ?? [])
    }

    private static let timeInput: JSON = ["type": "string", "description": "Local date and time, like 2026-11-27 18:00. A date alone means 9:00."]

    private static let add = Tool(
        name: "add_reminder",
        description: "Sets a reminder at a time in Apple's Reminders, so it goes off even with the Mac asleep and shows on "
            + "the user's iPhone. For \"remind me about this\", put the page's address in url.",
        schema: Toolbox.schema([
            "text": ["type": "string", "description": "What to do, short, like \"Call mom\"."],
            "at": timeInput,
            "repeat": ["type": "string", "enum": .array(AppleReminders.Repeat.allCases.map { .string($0.rawValue) })],
            "url": ["type": "string"],
        ], optional: ["repeat", "url"])
    ) { input in
        guard let text = input["text"]?.string, !text.isEmpty else { return .error("Say what to be reminded of.") }
        guard let due = input["at"]?.string.flatMap({ time($0, calendar: .current) }) else {
            return .error("Give the time like 2026-11-27 18:00.")
        }
        guard due > .now else { return .error("That time has already passed.") }
        let repeating = input["repeat"]?.string.flatMap(AppleReminders.Repeat.init)
        do {
            let item = try await AppleReminders.add(text, at: due, repeating: repeating, url: input["url"]?.string.flatMap(URL.init))
            return Tool.Result("Set for \(describe(due))\(repeating.map { ", repeating \($0.rawValue)" } ?? "") in Reminders [\(item.id)].")
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static func addSmart(_ book: ReminderBook) -> Tool {
        Tool(
            name: "add_smart_reminder",
            description: "Sets a reminder that waits for something on the Mac instead of a time: when an app opens, when a "
                + "file lands in Downloads, or at a time only if someone hasn't replied in Messages (one-to-one chats). "
                + "It shows in the notch once, and gives up after 30 days.",
            schema: Toolbox.schema([
                "text": ["type": "string", "description": "What to do, short, like \"Reply to Priya\"."],
                "when": ["type": "string", "enum": ["app_opens", "file_arrives", "no_reply"]],
                "app": ["type": "string", "description": "For app_opens: the app's name."],
                "file_words": ["type": "array", "items": ["type": "string"],
                               "description": "For file_arrives: words the file name will have, like [\"airtel invoice\"]. Any one phrase is enough."],
                "person": ["type": "string", "description": "For no_reply: a contact's name or a number."],
                "at": timeInput,
            ], optional: ["app", "file_words", "person", "at"])
        ) { input in
            guard let text = input["text"]?.string, !text.isEmpty else { return .error("Say what to be reminded of.") }
            do {
                let reminder = try await book.add(text, when: smartTrigger(input))
                return Tool.Result("Set: Case will remind the user \(waitsFor(reminder.trigger)) [\(reminder.id)].")
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    private static func list(_ book: ReminderBook?) -> Tool {
        Tool(
            name: "list_reminders",
            description: "The user's reminders: ones in Apple's Reminders that aren't done, and smart ones waiting in Case.",
            schema: Toolbox.schema([:])
        ) { _ in
            var sections: [String] = []
            do {
                let items = try await AppleReminders.upcoming()
                let lines = items.prefix(40).map { item in
                    "- [\(item.id)] \(item.title)" + (item.due.map { " · \(describe($0))" } ?? "") + (item.isRepeating ? " (repeats)" : "")
                }
                sections.append("In Reminders:\n" + (lines.isEmpty ? "(none)" : lines.joined(separator: "\n")))
            } catch {
                sections.append("Reminders: \(error.localizedDescription)")
            }
            if let book {
                let lines = await book.reminders.map { "- [\($0.id)] \($0.text) · \(waitsFor($0))" }
                sections.append("Waiting in Case:\n" + (lines.isEmpty ? "(none)" : lines.joined(separator: "\n")))
            }
            return Tool.Result(sections.joined(separator: "\n\n"))
        }
    }

    private static func finish(_ book: ReminderBook?, confirm: @escaping Confirm) -> Tool {
        Tool(
            name: "finish_reminder",
            description: "Marks a reminder done, or deletes it, by its id from list_reminders. Deleting one from Reminders asks the user first.",
            schema: Toolbox.schema(["id": ["type": "string"], "action": ["type": "string", "enum": ["done", "delete"]]])
        ) { input in
            let id = input["id"]?.string ?? ""
            let deleting = input["action"]?.string == "delete"
            if id.hasPrefix("case-") {
                guard let reminder = await book?.remove(id) else { return .error("There's no reminder with that id.") }
                return Tool.Result("\(deleting ? "Deleted" : "Done"): \(reminder.text)")
            }
            do {
                guard deleting else { return Tool.Result("Done: \(try await AppleReminders.complete(id).title)") }
                let title = try await AppleReminders.upcoming().first { $0.id == id }?.title ?? "this reminder"
                guard await confirm(Confirmation(title: "Delete \u{201C}\(title)\u{201D}?", detail: "From Reminders", action: "Delete")) else {
                    return .error("The user said no, so the reminder is still there.")
                }
                return Tool.Result("Deleted: \(try await AppleReminders.delete(id).title)")
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    // MARK: Smart triggers

    private static func smartTrigger(_ input: JSON) async throws -> SmartReminder.Trigger {
        switch input["when"]?.string {
        case "app_opens":
            let name = input["app"]?.string ?? ""
            guard let app = Apps.identity(of: name) else { throw ToolError("No app called \(name) is installed.") }
            return .appOpens(bundleID: app.bundleID, name: app.name)
        case "file_arrives":
            return .fileArrives(phrases: input["file_words"]?.array?.compactMap(\.string) ?? [])
        case "no_reply":
            let who = input["person"]?.string ?? ""
            guard let due = input["at"]?.string.flatMap({ time($0, calendar: .current) }) else {
                throw ToolError("Give the time to check, like 2026-11-27 21:00.")
            }
            switch await Messages.recipient(for: who) {
            case .nobody: throw ToolError("No contact called \(who). Ask the user for their number.")
            case .several(let choices):
                let list = choices.map { "- \($0.name): \($0.address)" }.joined(separator: "\n")
                throw ToolError("More than one match. Ask the user which one, then use that number:\n\(list)")
            case .found(let person):
                return .noReply(name: person.name, address: person.address, at: due)
            }
        default:
            throw ToolError("when must be app_opens, file_arrives or no_reply.")
        }
    }

    static func waitsFor(_ reminder: SmartReminder) -> String {
        switch reminder.state {
        case .waiting: waitsFor(reminder.trigger)
        case .shown: "showing now"
        case .snoozed(let until): "snoozed until \(describe(until))"
        }
    }

    static func waitsFor(_ trigger: SmartReminder.Trigger) -> String {
        switch trigger {
        case .appOpens(_, let name): "when \(name) opens"
        case .fileArrives(let phrases):
            "when a file named \(phrases.map { "\u{201C}\($0)\u{201D}" }.joined(separator: " or ")) lands in Downloads"
        case .noReply(let name, _, let at): "at \(describe(at)) if \(name) hasn't replied"
        case .at(let at, _): "at \(describe(at))"
        }
    }

    // MARK: Times

    /// "2026-11-27 18:00", "2026-11-27T18:00" or "2026-11-27" (which means 9:00), in the user's time zone.
    static func time(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces).split { $0 == "T" || $0 == " " }
        guard let first = parts.first, let day = Day(first), parts.count <= 2 else { return nil }
        guard parts.count == 2 else { return day.at(hour: 9, in: calendar) }
        let clock = parts[1].split(separator: ":").compactMap { Int($0) }
        guard (2...3).contains(clock.count), (0..<24).contains(clock[0]), (0..<60).contains(clock[1]) else { return nil }
        return day.at(hour: clock[0], minute: clock[1], in: calendar)
    }

    /// "Fri 27 Nov, 6:00 PM"
    private static func describe(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
}

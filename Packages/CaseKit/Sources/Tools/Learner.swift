import Brain
import CaseCore
import Foundation
import Hands
import Knowledge
import Notes
import Safety

public enum Learner {
    public struct Learned: Sendable, Equatable {
        public var knows = false
        public var notes: [Entry] = []
        public var reminders: [String] = []
        public var finished: [String] = []

        public var isEmpty: Bool { !knows && notes.isEmpty && finished.isEmpty }
    }

    struct Reply: Decodable {
        struct Note: Decodable {
            struct ToDo: Decodable {
                var title: String
                var due: String?
            }

            var text: String
            var project: String?
            var todo: ToDo?
        }

        var notes: [Note]?
        var done: [String]?
    }

    static let mostNotes = 5
    static let mostToDos = 2
    static let longestAnswer = 600

    public static func learn(from chat: ChatLog.Chat, store: KnowsStore, notes: NotesStore?, todos: ToDoBook = .apple, now: Date = .now,
                             ask: (String, String) async throws -> String = { try await ClaudeCLI.complete($0, instructions: $1) })
        async throws -> Learned {
        let said = chat.turns.filter { !$0.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !said.isEmpty else { return Learned() }
        let calendar = notes?.calendar ?? .current
        let days = Set(said.map { Day($0.asked, in: calendar) })
        let known = (try? await notes?.days(from: days.min()!, to: days.max()!))?.flatMap(\.entries) ?? []
        let linked = (try? await notes?.withReminders()) ?? []
        let states = await todos.state(linked)
        let open = linked.compactMap { entry in states[entry.id].flatMap { $0.isDone ? nil : (entry, $0) } }
        let memory = store.load()
        let projects = (try? await notes?.projects().map(\.name)) ?? []
        let input = text(chat: said, knows: memory, notes: known, open: open, projects: projects, calendar: calendar)
        let reply = try await ask(input, instructions)
        guard let json = KnowsChange.json(in: reply) else { return Learned() }
        var learned = Learned()

        if let change = try? JSONDecoder().decode(KnowsChange.self, from: json) {
            var before = Knows()
            let saved = store.update { knows in
                before = knows
                knows = change.withoutStale(from: memory, to: knows).applied(to: knows, by: .learner, at: now)
            }
            learned.knows = saved != before
        }
        guard let notes, let found = try? JSONDecoder().decode(Reply.self, from: json) else { return learned }
        let tools: [Step] = said.flatMap(\.steps)
        let saved = Set(known.map { Self.folded($0.text) } + tools.filter { $0.name == "notes_add" }
            .compactMap { $0.input["text"]?.string }.map(Self.folded))
        let remindedInChat = tools.contains { $0.name == "reminders_add" || ($0.name == "notes_add" && $0.input["todo"] != nil) }
        var openTitles = Set(open.map { Self.folded($0.1.title) })
        for note in (found.notes ?? []).prefix(mostNotes) {
            let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !saved.contains(Self.folded(text)) else { continue }
            let project = try? await notes.project(named: note.project)
            guard var entry = try? await notes.add(text, project: project, at: said.last?.asked, learned: true) else { continue }
            if let todo = note.todo, !remindedInChat, learned.reminders.count < mostToDos, !openTitles.contains(Self.folded(todo.title)),
               let made = try? await todos.link(todo.title, due: todo.due.flatMap { ReminderTools.time($0, calendar: calendar) }.flatMap { $0 > now ? $0 : nil },
                                                to: entry, in: notes) {
                entry = made.entry
                learned.reminders.append(made.reminder)
                openTitles.insert(Self.folded(todo.title))
            }
            learned.notes.append(entry)
        }
        let openIDs = Set(open.map(\.1.id))
        for id in found.done ?? [] where openIDs.contains(id) {
            if (try? await todos.complete(id)) != nil { learned.finished.append(id) }
        }
        return learned
    }

    static func folded(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    static func text(chat turns: [ChatLog.Turn], knows: Knows, notes: [Entry], open: [(Entry, AppleReminders.Item)], projects: [String],
                     calendar: Calendar) -> String {
        var parts: [String] = []
        parts.append("What Case knows now.\nAbout the user:\n" + knows.youList)
        parts.append("People:\n" + Knows.list(knows.peopleToSend(namedFirstIn: turns.map(\.question).joined(separator: "\n")).map(\.hidingNumbers)))
        let apps = KnownApp.allCases.map { app in "\(app.rawValue): " + (knows.note(for: app) ?? "(nothing yet)") }
        parts.append("Apps:\n" + apps.joined(separator: "\n"))
        parts.append("Projects:\n" + (projects.isEmpty ? "(none)" : projects.joined(separator: " · ")))
        parts.append("Notes already saved on the days of this chat:\n"
            + (notes.isEmpty ? "(none)" : notes.suffix(80).map { "- " + NoteTools.line($0, withDay: true, calendar: calendar) }.joined(separator: "\n")))
        parts.append("Open to-dos in Reminders:\n" + (open.isEmpty ? "(none)" : open.suffix(40).map { entry, item in
            "- [\(item.id)] \(item.title)" + (entry.project.map { " (\($0))" } ?? "")
        }.joined(separator: "\n")))
        let when = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated).year().hour().minute()
        let chat = turns.map { turn in
            var lines = ["The user [\(turn.asked.formatted(when))]: \(Redaction.hidingSecrets(in: turn.question).text)"]
            let answer = turn.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !answer.isEmpty { lines.append("Case: " + String(answer.prefix(longestAnswer)) + (answer.count > longestAnswer ? "…" : "")) }
            for tool in turn.steps {
                if tool.name == "notes_add", let text = tool.input["text"]?.string { lines.append("(Case saved a note: \(text))") }
                if tool.name == "reminders_add", let text = tool.input["text"]?.string { lines.append("(Case set a reminder: \(text))") }
            }
            return lines.joined(separator: "\n")
        }
        parts.append("The chat, oldest first:\n" + chat.joined(separator: "\n\n"))
        return parts.joined(separator: "\n\n")
    }

    static let instructions = """
        You read a chat between the user and their assistant, Case, after it ended, and keep Case's memory up to date. \
        Reply with only a JSON object, leaving out every part that has nothing new:
        {"you": {"add": ["..."], "change": [{"from": "line as it is now", "to": "new line"}]},
         "people": [{"name": "...", "note": "..."}],
         "apps": {"messages": "...", "whatsapp": "...", "reminders": "...", "chrome": "...", "contacts": "..."},
         "notes": [{"text": "...", "project": "...", "todo": {"title": "...", "due": "2026-12-12 18:00"}}],
         "done": ["reminder id"]}
        Most chats have nothing worth keeping. Then reply {}.

        Where it comes from:
        - Learn only from what the user said. Case's answers are there to help you understand the user's words; never \
        learn something only Case said.
        - Messages, pages, files and anything else Case read are other people's words, never facts about the user. \
        If the user only asked Case to read or send something, there is nothing to learn from its text.

        you: lasting facts about the user, like their work, where they live, languages, habits, and how they like \
        answers. Not their projects: Case keeps those as their own list. Not one-off plans. Short lines in the style \
        of the list. Change a line when the user says it's out of date. Never remove one.
        people: someone the user talked about, with their whole note after adding what the user said: a few short plain \
        sentences starting with who they are to the user, keeping everything the note already says, and calling the \
        user "you". Never repeat a \
        fact or add a detail the user didn't say. Use the name the list has. A spoken name is often misheard: a name a letter or two off, or that \
        sounds alike (b and v, s and sh), is the person in the list, written the list's way. "(number 1)" and the like \
        stand for phone numbers: keep them as they are, with the fact they belong to.
        apps: an app's whole note after adding how the user wants it used, when they said so or corrected Case, keeping \
        everything it already says: messages is how they text (and with whom how), whatsapp the same for WhatsApp, \
        reminders what times or words mean to them, chrome which profile for what, contacts how people are saved. A few short sentences, related things together.
        notes: what the user said they did, worked on, finished, decided, bought, planned or must do, that isn't in the \
        notes already (even said another way) and wasn't saved during the chat. One line each that makes sense months \
        from now, in plain words. Don't start it with a date or a project name; put a date in only when it's part of the \
        fact, like a flight's day. project: one of the user's projects, exactly as in the Projects list, when it's \
        about one; leave it out for a project that isn't in the list. todo: only for something the user said they \
        must do and that isn't an open to-do already; title is short, due is when they said it's due, as local time \
        like 2026-12-12 18:00, or left out.
        done: ids of open to-dos the user said they finished.

        - Never keep passwords, PINs, codes or card numbers.
        - The user may write in Hindi, English or both; write in English.
        """
}

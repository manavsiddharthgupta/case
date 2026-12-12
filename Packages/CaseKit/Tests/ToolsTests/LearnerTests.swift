import CaseCore
import Foundation
import Hands
import Knowledge
import Notes
@testable import Tools
import Testing

struct LearnerTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "learner-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let now = Date.now

    private var store: KnowsStore { KnowsStore(folder: folder.appending(path: "knows")) }

    private func notes() throws -> NotesStore { try NotesStore(folder: folder.appending(path: "notes"), index: nil) }

    private let reminders = FakeReminders()
    private var book: ToDoBook { reminders.book }

    private func chat(_ questions: [String], tools: [Step] = []) -> ChatLog.Chat {
        var turns = questions.enumerated().map { index, question in
            ChatLog.Turn(id: "\(index)", question: question, asked: now.addingTimeInterval(Double(index - questions.count) * 60),
                         answer: "Done.", status: .done)
        }
        if !turns.isEmpty { turns[turns.count - 1].parts = tools.map(AnswerPart.step) + [.text("Done.")] }
        return ChatLog.Chat(id: "chat", turns: turns)
    }

    @Test func whatTheUserSaidIsKeptAndSaved() async throws {
        store.save(Knows(you: ["Projects: Case, PMS assistant"], people: [Person(name: "Priya Sharma", note: "Sister. Lives in Pune.")]))
        let notes = try notes()
        var sent = ""
        try await notes.createProject("Case")
        let learned = try await Learner.learn(from: chat(["Priya moved to Bengaluru", "fixed the notch bug and finished the WhatsApp design"]),
                                              store: store, notes: notes, todos: book) { text, instructions in
            sent = text
            #expect(instructions.contains("Learn only from what the user said"))
            return #"""
            {"people": [{"name": "Priya", "note": "Sister. Lives in Bengaluru."}],
             "you": {"add": ["Hours: often works past midnight"]},
             "notes": [{"text": "Fixed the notch bug", "project": "Case"}, {"text": "Finished the WhatsApp design", "project": "Case"}]}
            """#
        }
        #expect(sent.contains("The user ["))
        #expect(sent.contains("Priya moved to Bengaluru"))
        #expect(sent.contains("- Priya Sharma: Sister. Lives in Pune."))
        #expect(learned.knows)
        let knows = store.load()
        #expect(knows.people.first?.note == "Sister. Lives in Bengaluru.")
        #expect(knows.you.contains("Hours: often works past midnight"))
        #expect(learned.notes.map(\.text) == ["Fixed the notch bug", "Finished the WhatsApp design"])
        #expect(learned.notes.allSatisfy { $0.project == "Case" && $0.source == .chat && $0.isLearned })
        let today = await notes.today
        #expect(try await notes.days(from: today, to: today).first?.entries.count == 2)
    }

    @Test func aHiddenNumberIsPutBackWhenTheLearnerKeepsIt() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister. Number: +91 98450 12345.")]))
        let learned = try await Learner.learn(from: chat(["Priya moved to Pune"]), store: store, notes: nil, todos: book) { text, _ in
            #expect(text.contains("- Priya: Sister. Number: (number 1)."))
            #expect(!text.contains("98450"))
            return #"{"people": [{"name": "Priya", "note": "Sister. Number: (number 1). Lives in Pune."}]}"#
        }
        #expect(learned.knows)
        #expect(store.load().person("priya")?.note == "Sister. Number: +91 98450 12345. Lives in Pune.")
    }

    @Test func aNumberTheLearnerDroppedIsPutBack() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister. Number: +91 98450 12345.")]))
        _ = try await Learner.learn(from: chat(["Priya moved to Pune"]), store: store, notes: nil, todos: book) { _, _ in
            #"{"people": [{"name": "Priya", "note": "Sister. Lives in Pune."}]}"#
        }
        #expect(store.load().person("priya")?.note == "Sister. Lives in Pune. Number: +91 98450 12345.")
    }

    @Test func theLearnerLeavesAloneWhatYouChangedMeanwhile() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister."), Person(name: "Saurabh", note: "Colleague.")],
                         apps: [.chrome: "Work profile for GitHub."]))
        let learned = try await Learner.learn(from: chat(["Priya moved to Pune, Saurabh leads the PMS assistant, I use Chrome home for shopping"]),
                                              store: store, notes: nil, todos: book) { _, _ in
            store.update { knows in
                knows.people[0].note = "Sister. Likes chess."
                knows.apps[.chrome] = "Work profile for GitHub. Delton for random things."
            }
            return #"""
            {"people": [{"name": "Priya", "note": "Sister. Lives in Pune."}, {"name": "Saurabh", "note": "Colleague. Leads the PMS assistant."}],
             "apps": {"chrome": "Work profile for GitHub. Home profile for shopping."},
             "you": {"add": ["City: Bengaluru"]}}
            """#
        }
        #expect(learned.knows)
        let knows = store.load()
        #expect(knows.person("priya")?.note == "Sister. Likes chess.", "your edit made meanwhile isn't overwritten")
        #expect(knows.apps[.chrome] == "Work profile for GitHub. Delton for random things.")
        #expect(knows.person("saurabh")?.note == "Colleague. Leads the PMS assistant.", "people you didn't touch are still learned")
        #expect(knows.you == ["City: Bengaluru"])
    }

    @Test func theLearnerNeverRemovesAnything() async throws {
        store.save(Knows(you: ["Name: Manav", "Work: 3S"], people: [Person(name: "Saurabh", note: "Colleague")]))
        let learned = try await Learner.learn(from: chat(["I don't work at 3S anymore"]), store: store, notes: nil, todos: book) { _, _ in
            #"{"you": {"remove": ["Work: 3S"]}, "people": [{"name": "Saurabh", "forget": true}]}"#
        }
        #expect(!learned.knows)
        #expect(store.load().you == ["Name: Manav", "Work: 3S"])
        #expect(store.load().people.count == 1)
    }

    @Test func notesAlreadySavedAreNotSavedAgain() async throws {
        let notes = try notes()
        try await notes.add("Paid the Airtel bill")
        let saved = Step(id: "s1", name: "notes_add", label: "Saving a note", input: ["text": "Booked the Goa flight for 12 Jan"], state: .done)
        let learned = try await Learner.learn(from: chat(["paid airtel", "booked goa"], tools: [saved]), store: store, notes: notes, todos: book) { text, _ in
            #expect(text.contains("Paid the Airtel bill"))
            #expect(text.contains("(Case saved a note: Booked the Goa flight for 12 Jan)"))
            return #"{"notes": [{"text": "paid the Airtel bill."}, {"text": "Booked the Goa flight for 12 Jan"}, {"text": "  "}]}"#
        }
        #expect(learned.notes.isEmpty)
    }

    @Test func aToDoBecomesALinkedReminderAndIsFinishedLater() async throws {
        let notes = try notes()
        try await notes.createProject("CartBook")
        let first = try await Learner.learn(from: chat(["I need to send the invoice by Friday"]), store: store, notes: notes, todos: book) { _, _ in
            #"{"notes": [{"text": "Send the invoice to the client", "project": "CartBook", "todo": {"title": "Send the invoice", "due": "2099-12-12 18:00"}}]}"#
        }
        let note = try #require(first.notes.first)
        let made = try #require(await reminders.made.first)
        #expect(made.title == "Send the invoice" && made.note == note.id && made.due != nil)
        #expect(note.reminder == made.id && first.reminders == [made.id])
        #expect(try await notes.note(note.id)?.reminder == made.id)

        let second = try await Learner.learn(from: chat(["sent the invoice"]), store: store, notes: notes, todos: book) { text, _ in
            #expect(text.contains("Open to-dos in Reminders:\n- [\(made.id)] Send the invoice (CartBook)"))
            return #"{"done": ["\#(made.id)", "not-a-reminder"]}"#
        }
        #expect(second.finished == [made.id])
        #expect(await reminders.completed == [made.id])
    }

    @Test func atMostTwoRemindersComeFromOneChat() async throws {
        let notes = try notes()
        let todos = (1...4).map { #"{"text": "Do thing \#($0)", "todo": {"title": "Do thing \#($0)"}}"# }.joined(separator: ",")
        let learned = try await Learner.learn(from: chat(["lots to do"]), store: store, notes: notes, todos: book) { _, _ in #"{"notes": [\#(todos)]}"# }
        #expect(learned.notes.count == 4)
        #expect(learned.reminders.count == Learner.mostToDos)
        #expect(await reminders.made.count == Learner.mostToDos)
    }

    @Test func noReminderWhenTheChatAlreadyMadeOne() async throws {
        let notes = try notes()
        let set = Step(id: "s1", name: "reminders_add", label: "Setting a reminder", input: ["text": "Call the CA", "at": "2099-01-01 10:00"], state: .done)
        let learned = try await Learner.learn(from: chat(["remind me to call the CA"], tools: [set]), store: store, notes: notes, todos: book) { text, _ in
            #expect(text.contains("(Case set a reminder: Call the CA)"))
            return #"{"notes": [{"text": "Must call the CA about the audit", "todo": {"title": "Call the CA"}}]}"#
        }
        #expect(learned.notes.count == 1 && learned.reminders.isEmpty)
        #expect(await reminders.made.isEmpty)
    }

    @Test func noReminderForATaskAlreadyOpen() async throws {
        let notes = try notes()
        let old = try await notes.add("Send the invoice", reminder: "R-old")
        reminders.open = [old.id: AppleReminders.Item(id: "R-old", title: "Send the invoice")]
        let learned = try await Learner.learn(from: chat(["still need to send the invoice"]), store: store, notes: notes, todos: book) { _, _ in
            #"{"notes": [{"text": "Invoice still not sent", "todo": {"title": "send the invoice"}}]}"#
        }
        #expect(learned.reminders.isEmpty)
    }

    @Test func aNoteFromAnEarlierChatGoesOnThatDay() async throws {
        let notes = try notes()
        let twoDaysAgo = now.addingTimeInterval(-2 * 86_400)
        let old = ChatLog.Chat(id: "old", turns: [ChatLog.Turn(id: "t", question: "fixed the notch bug", asked: twoDaysAgo, status: .done)])
        let learned = try await Learner.learn(from: old, store: store, notes: notes, todos: book) { _, _ in #"{"notes": [{"text": "Fixed the notch bug"}]}"# }
        #expect(learned.notes.first?.at == twoDaysAgo)
        let day = Day(twoDaysAgo, in: await notes.calendar)
        #expect(try await notes.days(from: day, to: day).first?.entries.map(\.text) == ["Fixed the notch bug"])
    }

    @Test func anEditMadeWhileClaudeThinksIsKept() async throws {
        store.save(Knows(you: ["Name: Manav"]))
        let store = store
        _ = try await Learner.learn(from: chat(["I live in Bengaluru"]), store: store, notes: nil, todos: book) { _, _ in
            store.save(Knows(you: ["Name: Manav", "Work: 3S"]))
            return #"{"you": {"add": ["Lives in Bengaluru"]}}"#
        }
        #expect(store.load().you == ["Name: Manav", "Work: 3S", "Lives in Bengaluru"])
    }

    @Test func aLineThatDoesNotFitIsNotCountedAsLearned() async throws {
        let full = (0..<60).map { "Fact number \($0) about the user, kept here" }
        store.save(Knows(you: full))
        let kept = store.load().you
        let learned = try await Learner.learn(from: chat(["I live in Bengaluru"]), store: store, notes: nil, todos: book) { _, _ in
            #"{"you": {"add": ["Lives in Bengaluru, in Koramangala, near the old airport road, with two cats"]}}"#
        }
        #expect(!learned.knows)
        #expect(store.load().you == kept)
    }

    @Test func aForgottenPersonIsNotLearnedAgain() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister")]))
        store.update { $0.forget("priya") }
        let learned = try await Learner.learn(from: chat(["Priya is coming over"]), store: store, notes: nil, todos: book) { _, _ in
            #"{"people": [{"name": "Priya", "about": "Sister"}]}"#
        }
        #expect(!learned.knows)
        #expect(store.load().people.isEmpty)
    }

    @Test func everyoneButNoNumbersGoToClaude() async throws {
        store.save(Knows(people: [Person(name: "Priya", note: "Sister. Number: +91 98450 12345."),
                                  Person(name: "Saurabh", note: "Colleague"), Person(name: "Dr. Mehta", note: "Dentist")]))
        var sent = ""
        _ = try await Learner.learn(from: chat(["ask Saurabh about the demo"]), store: store, notes: nil, todos: book) { text, _ in
            sent = text
            return "{}"
        }
        #expect(sent.contains("Priya: Sister"))
        #expect(sent.contains("Saurabh: Colleague"))
        #expect(sent.contains("Dr. Mehta: Dentist"))
        #expect(!sent.contains("98450"))
    }

    @Test func nothingToKeepChangesNothing() async throws {
        let learned = try await Learner.learn(from: chat(["what's the weather"]), store: store, notes: try notes(), todos: book) { _, _ in "{}" }
        #expect(learned.isEmpty)
        let none = try await Learner.learn(from: chat(["hi"]), store: store, notes: nil, todos: book) { _, _ in "Nothing to keep here." }
        #expect(none.isEmpty)
    }

    @Test func atMostAFewNotesComeFromOneChat() async throws {
        let notes = try notes()
        let many = (1...9).map { #"{"text": "Did thing number \#($0)"}"# }.joined(separator: ",")
        let learned = try await Learner.learn(from: chat(["did lots"]), store: store, notes: notes, todos: book) { _, _ in #"{"notes": [\#(many)]}"# }
        #expect(learned.notes.count == Learner.mostNotes)
    }

    @Test func passwordsInWhatTheUserSaidAreHiddenFromClaude() async throws {
        var sent = ""
        _ = try await Learner.learn(from: chat(["my wifi password: hunter22"]), store: store, notes: nil, todos: book) { text, _ in
            sent = text
            return "{}"
        }
        #expect(!sent.contains("hunter22"))
    }
}

final class FakeReminders: @unchecked Sendable {
    struct Made: Equatable {
        var id: String
        var title: String
        var due: Date?
        var note: String
    }

    private let lock = NSLock()
    private var _made: [Made] = []
    private var _completed: [String] = []
    private var _open: [String: AppleReminders.Item] = [:]

    var made: [Made] { lock.withLock { _made } }
    var completed: [String] { lock.withLock { _completed } }
    var open: [String: AppleReminders.Item] {
        get { lock.withLock { _open } }
        set { lock.withLock { _open = newValue } }
    }

    var book: ToDoBook {
        ToDoBook(state: { [self] entries in
            lock.withLock {
                Dictionary(entries.compactMap { entry in
                    if let item = _open[entry.id] { return (entry.id, item) }
                    guard let made = _made.first(where: { $0.id == entry.reminder }) else { return nil }
                    return (entry.id, AppleReminders.Item(id: made.id, title: made.title, due: made.due, isDone: _completed.contains(made.id)))
                }, uniquingKeysWith: { first, _ in first })
            }
        }, make: { [self] title, due, note in
            lock.withLock {
                let id = "R-\(_made.count + 1)"
                _made.append(Made(id: id, title: title, due: due, note: note))
                return id
            }
        }, complete: { [self] id in
            lock.withLock { _completed.append(id) }
        })
    }
}

struct ChatsToLearnTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func chat(_ id: String, minutesAgo: [Double]) -> ChatLog.Chat {
        ChatLog.Chat(id: id, turns: minutesAgo.enumerated().map { index, ago in
            ChatLog.Turn(id: "\(id)\(index)", question: "q\(index)", asked: now - ago * 60, status: .done, ended: now - ago * 60 + 5)
        })
    }

    @Test func finishedChatsNotLearnedYetComeOldestFirst() {
        let chats = [chat("new", minutesAgo: [3]), chat("old", minutesAgo: [300, 290]), chat("current", minutesAgo: [10])]
        #expect(ChatLog.toLearn(chats, learned: [:], now: now, besides: "current").map(\.id) == ["old", "new"])
    }

    @Test func aChatStillGoingOrTooOldIsLeft() {
        let chats = [chat("going", minutesAgo: [0.2]), chat("ancient", minutesAgo: [5 * 1440])]
        #expect(ChatLog.toLearn(chats, learned: [:], now: now, besides: nil).isEmpty)
    }

    @Test func aReopenedChatOnlyBringsItsNewTurns() {
        let chats = [chat("a", minutesAgo: [100, 90, 20])]
        let learned = ["a": now - 90 * 60]
        let left = ChatLog.toLearn(chats, learned: learned, now: now, besides: nil)
        #expect(left.first?.turns.map(\.question) == ["q2"])
        #expect(ChatLog.toLearn(chats, learned: ["a": now - 20 * 60], now: now, besides: nil).isEmpty)
    }

    @Test func learnedAndLookedUpAreReadFromTheLog() {
        let entries: [[String: JSON]] = [
            ["event": "asked", "chat": "a", "turn": "t", "question": "when's Priya coming", "at": .string(now.ISO8601Format())],
            ["event": "looked up", "chat": "a", "turn": "t", "at": .string(now.ISO8601Format()),
             "used": [["kind": "person", "title": "Priya", "text": "Sister"], ["kind": "nonsense", "title": "x"]]],
            ["event": "learned", "chat": "a", "turn": "", "up to": .string((now - 60).ISO8601Format()), "at": .string(now.ISO8601Format())],
            ["event": "learned", "chat": "a", "turn": "", "up to": .string((now - 600).ISO8601Format()), "at": .string(now.ISO8601Format())],
        ]
        #expect(ChatLog.chats(in: entries).first?.turns.first?.used == [ChatLog.Used(kind: .person, title: "Priya", text: "Sister")])
        #expect(ChatLog.learned(in: entries) == ["a": now - 60])
    }

    // WhatsApp messages are other people's words: the learner never sees what was sent, read or replied to.
    @Test func theLearnerNeverReadsWhatsApp() {
        var turn = ChatLog.Turn(id: "t", question: "say I'm on my way", asked: now,
                                repliesTo: QuotedMessage(app: "WhatsApp", chat: "mom@s.whatsapp.net", sender: "Mom", text: "QUOTED-SECRET"),
                                status: .done)
        turn.parts = [
            .step(Step(id: "s1", name: "whatsapp_read", label: "Reading WhatsApp with Mom", input: ["person": "Mom"], state: .done)),
            .step(Step(id: "s2", name: "whatsapp_send", label: "Sending on WhatsApp to Mom", input: ["to": "Mom", "text": "SENT-SECRET"],
                       state: .done, outcome: "sent to Mom")),
            .text("Done, told her."),
        ]
        let text = Learner.text(chat: [turn], knows: Knows(), notes: [], open: [], projects: [], calendar: .current)
        #expect(text.contains("say I'm on my way") && text.contains("Done, told her."))
        #expect(!text.contains("QUOTED-SECRET") && !text.contains("SENT-SECRET"))
    }
}

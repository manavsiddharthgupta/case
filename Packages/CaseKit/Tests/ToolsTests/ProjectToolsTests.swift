import Brain
import CaseCore
import Foundation
import Hands
import Knowledge
@testable import Notes
@testable import Tools
import Testing

final class ProjectToolsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "project-tools-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let reminders = FakeReminders()
    private lazy var notes = try! NotesStore(folder: folder, index: nil)

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func tool(_ name: String) throws -> Tool {
        try #require(NoteTools.all(notes: notes, pageInFront: { nil }, todos: reminders.book).first { $0.name == name })
    }

    @Test func everyProjectToolIsThereWithALabel() throws {
        let names = NoteTools.all(notes: notes, pageInFront: { nil }, todos: reminders.book).map(\.name)
        for name in ["create_project", "rename_project", "delete_project", "move_notes"] {
            #expect(names.contains(name))
        }
        #expect(Toolbox.label(for: "create_project", input: ["name": "CartBook"]) == "Making the project CartBook")
        #expect(Toolbox.label(for: "rename_project", input: ["name": "MFA", "to": "Luma Manning (MFA)"]) == "Renaming the project to Luma Manning (MFA)")
        #expect(Toolbox.label(for: "delete_project", input: ["name": "askluma"]) == "Deleting the project askluma")
        #expect(Toolbox.label(for: "delete_project", input: [:]) == "Deleting a project")
        #expect(Toolbox.label(for: "move_notes", input: ["ids": ["a"]]) == "Moving notes")
    }

    @Test func addNoteRefusesAMadeUpProjectAndSaysTheRealOnes() async throws {
        try await notes.createProject("Luma Manning (MFA)")
        let reply = try await tool("add_note").run(["text": "Add the org logo to the API", "project": "Luma Manning",
                                                     "todo": ["title": "Add the org logo"]])
        #expect(reply.isError)
        #expect(reply.text.contains("Nothing was saved."))
        #expect(reply.text.contains("The projects are: Luma Manning (MFA)."))
        #expect(reply.text.contains("create_project first"))
        #expect(reminders.made.isEmpty, "no reminder for a note that wasn't saved")
        #expect(try await notes.projects().map(\.name) == ["Luma Manning (MFA)"])
    }

    @Test func createProject() async throws {
        #expect(try await tool("create_project").run(["name": "CartBook"]).text == "Made the project CartBook.")
        #expect(try await tool("create_project").run(["name": "cartbook"]).text == "CartBook is already a project, so nothing changed.")
        #expect(try await tool("create_project").run(["name": "  "]).isError)
        #expect(try await tool("create_project").run([:]).isError)
    }

    @Test func renameProjectSaysWhetherItMerged() async throws {
        try await notes.createProject("MFA")
        try await notes.createProject("Luma Manning (MFA)")
        try await notes.add("a", project: "MFA")
        try await notes.add("b", project: "MFA")
        let merged = try await tool("rename_project").run(["name": "MFA", "to": "Luma Manning (MFA)"])
        #expect(merged.text == "Merged into Luma Manning (MFA); 2 notes moved.")
        let renamed = try await tool("rename_project").run(["name": "Luma Manning (MFA)", "to": "Luma Manning"])
        #expect(renamed.text == "Renamed to Luma Manning; 2 notes changed.")
        let missing = try await tool("rename_project").run(["name": "MFA", "to": "X"])
        #expect(missing.isError && missing.text.contains("The projects are: Luma Manning."))
    }

    @Test func deleteProjectSaysTheNotesStay() async throws {
        try await notes.createProject("askluma")
        try await notes.createProject("Empty")
        try await notes.add("a", project: "askluma")
        #expect(try await tool("delete_project").run(["name": "askluma"]).text == "Deleted the project askluma. Its 1 note stays, with no project.")
        #expect(try await tool("delete_project").run(["name": "Empty"]).text == "Deleted the project Empty. It had no notes.")
        #expect(try await tool("delete_project").run(["name": "Empty"]).isError)
        #expect(try await notes.days(from: await notes.today, to: await notes.today).first?.entries.count == 1)
    }

    @Test func moveNotesTakesIdsTheWayTheyAreShown() async throws {
        try await notes.createProject("Case")
        let one = try await notes.add("one")
        let two = try await notes.add("two")
        let reply = try await tool("move_notes").run(["ids": [.string("[\(one.id)]"), .string(" \(two.id) "), "ghost"], "project": "case"])
        #expect(reply.text == "Moved 2 notes to Case. No note has the id [ghost].")
        #expect(try await notes.note(one.id)?.project == "Case")
        let out = try await tool("move_notes").run(["ids": [.string(one.id)], "project": ""])
        #expect(out.text == "Took 1 note out of their project.")
        #expect(try await notes.note(one.id)?.project == nil)
    }

    @Test func moveNotesRefusesWhatItCantDo() async throws {
        try await notes.createProject("Case")
        let one = try await notes.add("one")
        #expect(try await tool("move_notes").run(["ids": [], "project": "Case"]).isError)
        #expect(try await tool("move_notes").run(["ids": ["", " "], "project": "Case"]).isError)
        #expect(try await tool("move_notes").run(["ids": ["nope"], "project": "Case"]).text.contains("No note has those ids"))
        let tooMany = (0...ProjectTools.mostMoved).map { JSON.string("id\($0)") }
        #expect(try await tool("move_notes").run(["ids": .array(tooMany), "project": "Case"]).text.contains("use rename_project"))
        let wrong = try await tool("move_notes").run(["ids": [.string(one.id)], "project": "Luma"])
        #expect(wrong.isError && wrong.text.hasPrefix("Nothing was moved."))
        #expect(try await notes.note(one.id)?.project == nil)
    }

    @Test func idsAreReadTheWayNotesShowThem() {
        #expect(ProjectTools.noteIDs(["[a1b2c3d4]", " e5f6 ", "", "[ ]", "x"]) == ["a1b2c3d4", "e5f6", "x"])
        #expect(ProjectTools.noteIDs(nil).isEmpty)
        #expect(ProjectTools.noteIDs(["ids": "not a list"]).isEmpty)
        #expect(ProjectTools.count(0) == "0 notes" && ProjectTools.count(1) == "1 note" && ProjectTools.count(2) == "2 notes")
    }

    @Test func renamingToItsOwnNameSaysNothingChanged() async throws {
        try await notes.createProject("Case")
        #expect(try await tool("rename_project").run(["name": "case", "to": "Case"]).text == "Renamed to Case; 0 notes changed.")
        #expect(try await tool("rename_project").run(["name": "Case", "to": ""]).text == "A project needs a name.")
    }

    @Test func theProjectsComeWithEveryMessage() async throws {
        try await notes.createProject("Luma Manning (MFA)")
        try await notes.createProject("askluma")
        try await notes.add("Paid the Airtel bill")
        let found = await Lookup.before("what's the weather in Goa", earlier: nil, knows: Knows(), notes: notes)
        #expect(found.isEmpty, "nothing was looked up")
        #expect(found.message(calendar: .current) == "[The user's projects: Luma Manning (MFA) · askluma]", "but the projects still come")
        let short = await Lookup.before("ok", earlier: nil, knows: Knows(), notes: notes)
        #expect(short.projects == ["Luma Manning (MFA)", "askluma"], "even for a message too short to search")
        let none = try NotesStore(folder: folder.appending(path: "empty"), index: nil)
        #expect(await Lookup.before("hi there", earlier: nil, knows: Knows(), notes: none).message(calendar: .current) == nil)
    }

    @Test func manyProjectsAllCome() async throws {
        for i in 0..<150 { try await notes.createProject("Project \(i)") }
        let found = await Lookup.before("hello", earlier: nil, knows: Knows(), notes: notes)
        #expect(found.projects.count == 150)
    }
}

struct LearnerProjectTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "learner-projects-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let reminders = FakeReminders()

    private func chat(_ question: String) -> ChatLog.Chat {
        ChatLog.Chat(id: "c", turns: [ChatLog.Turn(id: "t", question: question, asked: .now.addingTimeInterval(-60), answer: "Done.", status: .done)])
    }

    @Test func aLearnedNoteForAMadeUpProjectIsSavedWithoutOne() async throws {
        let notes = try NotesStore(folder: folder.appending(path: "notes"), index: nil)
        let store = KnowsStore(folder: folder.appending(path: "knows"))
        try await notes.createProject("Luma Manning (MFA)")
        var sent = ""
        let learned = try await Learner.learn(from: chat("did the logo API and merged Vipul's PR"), store: store, notes: notes,
                                              todos: reminders.book) { text, instructions in
            sent = text
            #expect(instructions.contains("Not their projects"))
            #expect(!instructions.contains("Projects line"))
            return #"""
            {"notes": [{"text": "Did the logo API", "project": "Luma Manning"},
                       {"text": "Merged Vipul's PR", "project": "luma manning (mfa)"},
                       {"text": "Bought milk"}]}
            """#
        }
        #expect(sent.contains("Projects:\nLuma Manning (MFA)"))
        #expect(learned.notes.map(\.project) == [nil, "Luma Manning (MFA)", nil])
        #expect(try await notes.projects() == [Project(name: "Luma Manning (MFA)", notes: 1)], "the learner never makes a project")
    }

    @Test func theLearnerSaysWhenThereAreNoProjects() {
        let text = Learner.text(chat: [chat("hi").turns[0]], knows: Knows(), notes: [], open: [], projects: [], calendar: .current)
        #expect(text.contains("Projects:\n(none)"))
    }
}

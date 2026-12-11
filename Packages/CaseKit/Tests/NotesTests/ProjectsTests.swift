import CaseCore
import Foundation
@testable import Notes
import Testing

final class ProjectsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "projects-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()
    private let now: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        now = Day("2026-11-27")!.at(hour: 14, in: calendar)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func store(_ index: String? = nil) throws -> NotesStore {
        let now = now
        return try NotesStore(folder: folder, index: index.map { folder.appending(path: $0) }, calendar: calendar) { now }
    }

    private func day(_ text: String, hour: Int = 10) -> Date { Day(text)!.at(hour: hour, in: calendar) }

    private func file(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }

    // MARK: Making projects

    @Test func aProjectAndAReminderComeBackAfterReopening() async throws {
        let notes = try store("notes.sqlite")
        try await notes.createProject("PMS assistant")
        try await notes.createProject("Case")
        let todo = try await notes.add("Send the invoice by Friday", project: "  PMS assistant ", reminder: "R-1")
        try await notes.add("Fixed the notch bug", project: "Case")
        try await notes.add("Read about Keycloak", source: .website, link: URL(string: "https://keycloak.org"))
        #expect(todo.project == "PMS assistant")

        let again = try store("fresh.sqlite")
        let entries = try #require(try await again.days(from: Day("2026-11-27")!, to: Day("2026-11-27")!).first?.entries)
        #expect(entries.map(\.project) == ["PMS assistant", "Case", nil])
        #expect(try await again.withReminders().map(\.text) == ["Send the invoice by Friday"])
    }

    @Test func aProjectKeepsTheCaseItWasMadeIn() async throws {
        let notes = try store()
        try await notes.createProject("CartBook")
        #expect(try await notes.add("Two-email flow done", project: "cartbook").project == "CartBook")
        let other = try await notes.add("Fixed the notch")
        #expect(try await notes.update(other.id) { $0.project = "CARTBOOK" }?.project == "CartBook")
    }

    @Test func aNoteForAProjectThatDoesntExistIsntSaved() async throws {
        let notes = try store()
        try await notes.createProject("Luma Manning (MFA)")
        try await notes.createProject("askluma")
        await #expect(throws: ProjectError.unknown("Luma Manning", known: ["Luma Manning (MFA)", "askluma"])) {
            try await notes.add("Add the org logo to the API", project: "Luma Manning")
        }
        #expect(try await notes.days(from: Day("2026-11-27")!, to: Day("2026-11-27")!).isEmpty, "nothing was written")
        #expect(try await notes.projects().map(\.name) == ["Luma Manning (MFA)", "askluma"], "and no project was made")
        let saved = try await notes.add("Keep this", project: nil)
        await #expect(throws: ProjectError.self) { try await notes.update(saved.id) { $0.project = "Ghost" } }
        #expect(try await notes.note(saved.id)?.project == nil)
        #expect(try await notes.add("Blank project", project: "   ").project == nil, "a blank project is no project")
    }

    @Test func theErrorListsNoProjectsWhenThereAreNone() {
        #expect(ProjectError.unknown("X", known: []).localizedDescription == "There's no project called \u{201C}X\u{201D}. There are no projects yet.")
        #expect(ProjectError.unknown("X", known: ["A", "B"]).localizedDescription.hasSuffix("The projects are: A, B."))
    }

    @Test func makingAProjectTwiceKeepsOne() async throws {
        let notes = try store()
        #expect(try await notes.createProject("CartBook") == ProjectCreated(name: "CartBook", isNew: true))
        #expect(try await notes.createProject("  cartbook ") == ProjectCreated(name: "CartBook", isNew: false))
        #expect(try await notes.createProject("CARTBOOK") == ProjectCreated(name: "CartBook", isNew: false))
        #expect(try await notes.projects() == [Project(name: "CartBook", notes: 0)])
    }

    @Test func aNameIsCleanedAndCut() async throws {
        let notes = try store()
        await #expect(throws: ProjectError.noName) { try await notes.createProject("   \n ") }
        #expect(try await notes.createProject("Payments\n  revamp ").name == "Payments revamp")
        #expect(try await notes.createProject(String(repeating: "a", count: 60)).name.count == 40)
        #expect(try await notes.createProject("x <!-- y").name == "x <!- y", "a name can't break a note's line")
        #expect(try await notes.createProject("नया प्रोजेक्ट 🚀").name == "नया प्रोजेक्ट 🚀")
        let names = try await notes.projects().map(\.name)
        #expect(names.count == 4)
        try await notes.add("Hindi works", project: "नया प्रोजेक्ट 🚀")
        let again = try store("other.sqlite")
        #expect(try await again.projects().first?.name == "नया प्रोजेक्ट 🚀")
    }

    @Test func aProjectWithNoNotesIsKeptAfterReopening() async throws {
        let notes = try store("a.sqlite")
        try await notes.createProject("Payments revamp")
        let again = try store("b.sqlite")
        #expect(try await again.projects() == [Project(name: "Payments revamp", notes: 0)])
    }

    @Test func projectsUsedOnlyByOldNotesAreFound() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = """
            # Monday, 2 March 2026

            - 10:00 · An old note <!-- case {"id":"o1","project":"MSMELabh"} -->
            - 11:00 · Another <!-- case {"id":"o2","project":"msmelabh"} -->
            - 12:00 · Third <!-- case {"id":"o3","project":"3S LLM"} -->
            """
        try old.write(to: folder.appending(path: "2026-03-02.md"), atomically: true, encoding: .utf8)
        let notes = try store()
        #expect(try await notes.projects() == [Project(name: "MSMELabh", notes: 2), Project(name: "3S LLM", notes: 1)],
                "notes older than 90 days count, and spellings that differ only in case are one project")
        #expect(try await notes.add("New", project: "3s llm").project == "3S LLM")
    }

    @Test func theBusiestProjectComesFirstAndEmptyOnesLast() async throws {
        let notes = try store()
        for name in ["Empty", "Small", "Big"] { try await notes.createProject(name) }
        try await notes.add("one", project: "Small")
        for text in ["a", "b", "c"] { try await notes.add(text, project: "Big") }
        #expect(try await notes.projects().map(\.name) == ["Big", "Small", "Empty"])
    }

    @Test func aBrokenProjectsFileIsTreatedAsEmpty() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appending(path: "projects.json"))
        let notes = try store()
        #expect(try await notes.projects().isEmpty)
        try await notes.createProject("Fresh")
        #expect(try await notes.projects().map(\.name) == ["Fresh"])
        try Data(#"["A", "a", " ", "B"]"#.utf8).write(to: folder.appending(path: "projects.json"))
        #expect(try await notes.projects().map(\.name) == ["A", "B"], "repeats and blanks in a hand-edited file are skipped")
    }

    // MARK: Renaming

    @Test func renamingMovesEveryNoteAndKeepsWhatElseTheyHave() async throws {
        let notes = try store()
        try await notes.createProject("MFA")
        let first = try await notes.add("Onboarding link lasts 365 days", project: "MFA", reminder: "R-1", at: day("2026-11-20"), learned: true)
        let second = try await notes.add("Keycloak page", source: .website, link: URL(string: "https://keycloak.org"), project: "mfa", at: day("2026-11-25"))
        let other = try await notes.add("Not this one", at: day("2026-11-25"))
        let renamed = try await notes.renameProject("mfa", to: "Luma Manning")
        #expect(renamed == ProjectRenamed(name: "Luma Manning", merged: false, moved: 2))
        let again = try #require(try await notes.note(first.id))
        #expect(again.project == "Luma Manning" && again.at == first.at && again.reminder == "R-1" && again.isLearned && again.text == first.text)
        let page = try #require(try await notes.note(second.id))
        #expect(page.project == "Luma Manning" && page.link == second.link && page.source == .website)
        #expect(try await notes.note(other.id)?.project == nil)
        #expect(try await notes.projects() == [Project(name: "Luma Manning", notes: 2)])
        #expect(file("2026-11-20.md").contains(#""project":"Luma Manning""#))
        #expect(!file("2026-11-20.md").contains("MFA"))
    }

    @Test func renamingIntoAnotherProjectMergesThem() async throws {
        let notes = try store()
        try await notes.createProject("Luma Manning (MFA)")
        try await notes.createProject("MFA")
        try await notes.add("One", project: "Luma Manning (MFA)")
        try await notes.add("Two", project: "MFA", at: day("2026-11-01"))
        try await notes.add("Three", project: "MFA", at: day("2026-10-01"))
        let renamed = try await notes.renameProject("MFA", to: "luma manning (mfa)")
        #expect(renamed == ProjectRenamed(name: "Luma Manning (MFA)", merged: true, moved: 2))
        #expect(try await notes.projects() == [Project(name: "Luma Manning (MFA)", notes: 3)])
        let again = try store("again.sqlite")
        #expect(try await again.projects() == [Project(name: "Luma Manning (MFA)", notes: 3)], "the merge is in the files, not just the index")
    }

    @Test func renamingCanChangeOnlyTheCase() async throws {
        let notes = try store()
        try await notes.createProject("askluma")
        try await notes.add("Fixed a bug", project: "askluma")
        #expect(try await notes.renameProject("askluma", to: "AskLuma") == ProjectRenamed(name: "AskLuma", merged: false, moved: 1))
        #expect(try await notes.projects() == [Project(name: "AskLuma", notes: 1)])
        let again = try store("again.sqlite")
        #expect(try await again.projects().map(\.name) == ["AskLuma"])
    }

    @Test func renamingToTheSameNameChangesNothing() async throws {
        let notes = try store()
        try await notes.createProject("Case")
        try await notes.add("x", project: "Case")
        let before = file("2026-11-27.md")
        #expect(try await notes.renameProject("case", to: " Case ") == ProjectRenamed(name: "Case", merged: false, moved: 0))
        #expect(file("2026-11-27.md") == before)
    }

    @Test func renamingAProjectWithNoNotes() async throws {
        let notes = try store()
        try await notes.createProject("Payments")
        #expect(try await notes.renameProject("Payments", to: "Payments revamp").moved == 0)
        #expect(try await notes.projects() == [Project(name: "Payments revamp", notes: 0)])
    }

    @Test func renamingAProjectOnlyOldNotesUseRemembersTheNewName() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "- 10:00 · Old <!-- case {\"id\":\"o1\",\"project\":\"3S LLM\"} -->\n".write(to: folder.appending(path: "2026-03-02.md"), atomically: true, encoding: .utf8)
        let notes = try store()
        #expect(try await notes.renameProject("3S LLM", to: "3S model").moved == 1)
        #expect(try await notes.projects() == [Project(name: "3S model", notes: 1)])
    }

    @Test func renamingSomethingThatIsntAProjectFails() async throws {
        let notes = try store()
        try await notes.createProject("Case")
        await #expect(throws: ProjectError.unknown("Nope", known: ["Case"])) { try await notes.renameProject("Nope", to: "X") }
        await #expect(throws: ProjectError.noName) { try await notes.renameProject("Case", to: "  ") }
        await #expect(throws: ProjectError.noName) { try await notes.renameProject(" ", to: "X") }
        #expect(try await notes.projects().map(\.name) == ["Case"])
    }

    @Test func handTypedLinesAndHeadingsSurviveARename() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = "# Friday, 27 November 2026\n\n- buy milk\nloose words\n- 09:00 · Plan <!-- case {\"id\":\"p1\",\"project\":\"Home\"} -->\n\n"
        try text.write(to: folder.appending(path: "2026-11-27.md"), atomically: true, encoding: .utf8)
        let notes = try store()
        try await notes.renameProject("Home", to: "House")
        let after = file("2026-11-27.md")
        #expect(after.hasPrefix("# Friday, 27 November 2026\n\n- buy milk\nloose words\n- 09:00 · Plan <!-- case "))
        #expect(after.contains(#""project":"House""#) && after.hasSuffix("\n\n"))
    }

    // MARK: Deleting

    @Test func deletingAProjectKeepsItsNotes() async throws {
        let notes = try store()
        try await notes.createProject("askluma")
        try await notes.createProject("Case")
        let one = try await notes.add("Fixed a bug", project: "askluma", reminder: "R-1")
        try await notes.add("Folder description question", project: "askluma", at: day("2026-11-01"))
        try await notes.add("Other", project: "Case")
        #expect(try await notes.deleteProject("ASKLUMA") == ProjectDeleted(name: "askluma", unlinked: 2))
        let kept = try #require(try await notes.note(one.id))
        #expect(kept.project == nil && kept.text == "Fixed a bug" && kept.reminder == "R-1" && kept.at == one.at)
        #expect(try await notes.projects() == [Project(name: "Case", notes: 1)])
        await #expect(throws: ProjectError.self) { try await notes.add("x", project: "askluma") }
        let again = try store("again.sqlite")
        #expect(try await again.projects().map(\.name) == ["Case"])
    }

    @Test func deletingAProjectWithNoNotes() async throws {
        let notes = try store()
        try await notes.createProject("Empty")
        #expect(try await notes.deleteProject("Empty") == ProjectDeleted(name: "Empty", unlinked: 0))
        #expect(try await notes.projects().isEmpty)
        await #expect(throws: ProjectError.unknown("Empty", known: [])) { try await notes.deleteProject("Empty") }
    }

    @Test func aDeletedProjectCanBeMadeAgain() async throws {
        let notes = try store()
        try await notes.createProject("Case")
        try await notes.deleteProject("Case")
        #expect(try await notes.createProject("Case").isNew)
    }

    // MARK: Moving

    @Test func movingNotesKeepsTheirDatesAndToDos() async throws {
        let notes = try store()
        try await notes.createProject("Luma Manning (MFA)")
        try await notes.createProject("askluma")
        let logo = try await notes.add("Add the org logo to the API", project: "askluma", reminder: "R-9", at: day("2026-11-20"))
        let pr = try await notes.add("Review Vipul's PR", project: "askluma", at: day("2026-11-27"))
        let done = try await notes.move([logo.id, pr.id, logo.id, "nope"], to: "luma manning (mfa)")
        #expect(done.moved.map(\.id).sorted() == [logo.id, pr.id].sorted())
        #expect(done.missing == ["nope"])
        let moved = try #require(try await notes.note(logo.id))
        #expect(moved.project == "Luma Manning (MFA)" && moved.at == logo.at && moved.reminder == "R-9")
        #expect(try await notes.withReminders().count == 1, "no second to-do is made")
        #expect(try await notes.days(from: Day("2026-11-01")!, to: Day("2026-11-30")!).flatMap(\.entries).count == 2, "no copies")
    }

    @Test func movingOutOfEveryProject() async throws {
        let notes = try store()
        try await notes.createProject("Case")
        let note = try await notes.add("x", project: "Case")
        for none: String? in [nil, "", "  "] {
            try await notes.update(note.id) { $0.project = "Case" }
            #expect(try await notes.move([note.id], to: none).moved.first?.project == nil)
        }
        #expect(try await notes.projects() == [Project(name: "Case", notes: 0)], "a made project stays when its notes leave")
    }

    @Test func movingToAProjectThatDoesntExistMovesNothing() async throws {
        let notes = try store()
        try await notes.createProject("Case")
        let note = try await notes.add("x", project: "Case")
        await #expect(throws: ProjectError.self) { try await notes.move([note.id], to: "Luma Manning") }
        #expect(try await notes.note(note.id)?.project == "Case")
        #expect(try await notes.move(["a", "b"], to: "Case") == NotesMoved(project: "Case", moved: [], missing: ["a", "b"]))
        #expect(try await notes.move([], to: "Case") == NotesMoved(project: "Case", moved: [], missing: []))
    }

    @Test func aNoteChangedOnDiskIsMovedAsItIsNow() async throws {
        let notes = try store()
        try await notes.createProject("Case")
        let note = try await notes.add("First words")
        let url = folder.appending(path: "2026-11-27.md")
        let edited = file("2026-11-27.md").replacing("First words", with: "Edited by hand")
        try edited.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(5)], ofItemAtPath: url.path)
        let moved = try await notes.move([note.id], to: "Case")
        #expect(moved.moved.first?.text == "Edited by hand")
        #expect(file("2026-11-27.md").contains("Edited by hand") && !file("2026-11-27.md").contains("First words"))
    }

    @Test func aRenamedProjectWithNoNotesKeepsItsPlace() async throws {
        let notes = try store()
        for name in ["First", "Second", "Third"] { try await notes.createProject(name) }
        try await notes.renameProject("Second", to: "Middle")
        #expect(try await notes.projects().map(\.name) == ["First", "Middle", "Third"])
        try await notes.renameProject("Third", to: "first")
        #expect(try await notes.projects().map(\.name) == ["First", "Middle"], "merging two empty projects leaves one")
    }

    @Test func mergingIntoAProjectOnlyOldNotesUse() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "- 10:00 · Old <!-- case {\"id\":\"o1\",\"project\":\"3S LLM\"} -->\n".write(to: folder.appending(path: "2026-03-02.md"), atomically: true, encoding: .utf8)
        let notes = try store()
        try await notes.createProject("3S model")
        try await notes.add("New", project: "3S model")
        let merged = try await notes.renameProject("3s model", to: "3S LLM")
        #expect(merged == ProjectRenamed(name: "3S LLM", merged: true, moved: 1))
        #expect(try await notes.projects() == [Project(name: "3S LLM", notes: 2)])
    }

    @Test func manyChangesAtOnceStayConsistent() async throws {
        let notes = try store()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<40 { group.addTask { _ = try await notes.createProject("P\(i % 20)") } }
            try await group.waitForAll()
        }
        #expect(try await notes.projects().count == 20, "making the same project twice at once still keeps one")
        var ids: [String] = []
        for i in 0..<100 { ids.append(try await notes.add("note \(i)", project: "P\(i % 20)").id) }
        let firstFive = Array(ids.prefix(5))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<10 { group.addTask { _ = try await notes.renameProject("P\(i)", to: "P\(i + 10)") } }
            group.addTask { _ = try await notes.move(firstFive, to: nil) }
            try await group.waitForAll()
        }
        let projects = try await notes.projects()
        #expect(projects.count == 10)
        #expect(projects.reduce(0) { $0 + $1.notes } == 95)
        let again = try store("again.sqlite")
        #expect(try await again.projects() == projects, "the files agree with the index")
    }

    // MARK: Lots of notes

    @Test func thousandsOfNotesAcrossAYearStayRight() async throws {
        let notes = try store()
        let names = (0..<12).map { "Project \($0)" }
        for name in names { try await notes.createProject(name) }
        var expected: [String: Int] = [:]
        var ids: [String: [String]] = [:]
        let start = Day("2025-11-28")!
        for i in 0..<3000 {
            let project = i % 7 == 0 ? nil : names[i % names.count]
            let at = start.adding(i % 365, in: calendar).at(hour: 8 + i % 12, minute: i % 60, in: calendar)
            let entry = try await notes.add("Note number \(i) about \(project ?? "nothing")", project: project, reminder: i % 10 == 0 ? "R-\(i)" : nil,
                                            at: at)
            if let project {
                expected[project, default: 0] += 1
                ids[project, default: []].append(entry.id)
            }
        }
        #expect(try await notes.projects().reduce(0) { $0 + $1.notes } == expected.values.reduce(0, +))
        #expect(try await notes.projects().allSatisfy { expected[$0.name] == $0.notes })

        let merged = try await notes.renameProject("Project 1", to: "Project 2")
        #expect(merged.merged && merged.moved == expected["Project 1"])
        let deleted = try await notes.deleteProject("Project 3")
        #expect(deleted.unlinked == expected["Project 3"])
        let picked = Array(ids["Project 4"]!.prefix(200))
        #expect(try await notes.move(picked, to: "Project 5").moved.count == 200)

        let again = try store("rebuilt.sqlite")
        let counts = Dictionary(uniqueKeysWithValues: try await again.projects().map { ($0.name, $0.notes) })
        #expect(counts["Project 1"] == nil && counts["Project 3"] == nil)
        #expect(counts["Project 2"] == expected["Project 2"]! + expected["Project 1"]!)
        #expect(counts["Project 4"] == expected["Project 4"]! - 200)
        #expect(counts["Project 5"] == expected["Project 5"]! + 200)
        let all = try await again.days(from: start, to: start.adding(400, in: calendar)).flatMap(\.entries)
        #expect(all.count == 3000, "no note was lost or copied")
        #expect(all.filter { $0.reminder != nil }.count == 300, "every to-do link stayed")
        #expect(Set(all.map(\.id)).count == 3000)
    }
}

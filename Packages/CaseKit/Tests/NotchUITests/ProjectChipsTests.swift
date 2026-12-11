import Foundation
@testable import NotchUI
import Testing

@MainActor
struct ProjectChipsTests {
    private func waitUntil(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func window(_ names: [String]) -> WindowModel {
        let window = WindowModel()
        window.undoFor = .milliseconds(50)
        window.projects = names.map { ProjectRow(name: $0, notes: 1) }
        return window
    }

    @Test func deletingWaitsForUndoThenDeletes() async throws {
        let window = window(["askluma", "Case"])
        window.notesProject = "askluma"
        var deleted: [String] = []
        window.onDeleteProject = { deleted.append($0) }
        window.deleteProject("askluma")
        #expect(window.notesProject == nil, "the page goes back to All")
        #expect(window.shownProjects.map(\.name) == ["Case"], "its tab hides while Undo shows")
        #expect(deleted.isEmpty)
        try await waitUntil { !deleted.isEmpty }
        #expect(deleted == ["askluma"])
    }

    @Test func undoKeepsTheProject() async throws {
        let window = window(["askluma", "Case"])
        var deleted: [String] = []
        window.onDeleteProject = { deleted.append($0) }
        window.deleteProject("askluma")
        window.undo(.project("askluma"))
        #expect(window.shownProjects.map(\.name) == ["askluma", "Case"])
        try await Task.sleep(for: .milliseconds(200))
        #expect(deleted.isEmpty)
    }

    @Test func deletingAnotherProjectLeavesThePickedOne() {
        let window = window(["askluma", "Case"])
        window.notesProject = "Case"
        window.deleteProject("askluma")
        #expect(window.notesProject == "Case")
    }

    @Test func twoDeletesAtOnceBothHappen() async throws {
        let window = window(["A", "B", "C"])
        var deleted: [String] = []
        window.onDeleteProject = { deleted.append($0) }
        window.deleteProject("A")
        window.deleteProject("B")
        #expect(window.shownProjects.map(\.name) == ["C"])
        try await waitUntil { deleted.count == 2 }
        #expect(Set(deleted) == ["A", "B"])
    }

    @Test func aRemindersTickIsFoundInAnyDay() {
        let window = WindowModel()
        window.reminderDays = [
            ReminderDay(id: "1", title: "Today", date: "", rows: [ReminderRow(id: "a", title: "a")]),
            ReminderDay(id: "2", title: "Yesterday", date: "", rows: [ReminderRow(id: "b", title: "b"), ReminderRow(id: "c", title: "c")]),
        ]
        window.markReminder("c", done: true)
        #expect(window.reminders.map(\.isDone) == [false, false, true])
        window.markReminder("c", done: false)
        window.markReminder("missing", done: true)
        #expect(window.reminders.allSatisfy { !$0.isDone })
        #expect(window.reminders.map(\.id) == ["a", "b", "c"])
    }
}

struct ProjectRenameTests {
    private let others = ["Luma Manning (MFA)", "askluma"]

    @Test func whatTheTypedNameWouldDo() {
        #expect(ProjectRename.outcome(of: "MFA", to: "MFA", others: others) == .unchanged)
        #expect(ProjectRename.outcome(of: "MFA", to: "   ", others: others) == .unchanged, "a blank name changes nothing")
        #expect(ProjectRename.outcome(of: "MFA", to: " MFA ", others: others) == .unchanged)
        #expect(ProjectRename.outcome(of: "MFA", to: "Luma", others: others) == .rename("Luma"))
        #expect(ProjectRename.outcome(of: "MFA", to: "luma manning (mfa)", others: others) == .merge(into: "Luma Manning (MFA)"))
        #expect(ProjectRename.outcome(of: "MFA", to: "mfa", others: others) == .rename("mfa"), "changing only the case is a rename")
        #expect(ProjectRename.outcome(of: "MFA", to: "Two\n  words", others: others) == .rename("Two words"))
        #expect(ProjectRename.outcome(of: "MFA", to: String(repeating: "x", count: 80), others: []) == .rename(String(repeating: "x", count: 40)))
        #expect(ProjectRename.outcome(of: "MFA", to: "नया 🚀", others: others) == .rename("नया 🚀"))
    }

    @Test func returnSavesAnyChangeButClickingAwayNeverMerges() {
        let rename = ProjectRename.rename("Luma"), merge = ProjectRename.merge(into: "askluma")
        #expect(rename.saves(.submitted) && merge.saves(.submitted))
        #expect(rename.saves(.leftField))
        #expect(!merge.saves(.leftField))
        #expect(!rename.saves(.cancelled) && !merge.saves(.cancelled))
        #expect(!ProjectRename.unchanged.saves(.submitted) && !ProjectRename.unchanged.saves(.leftField))
    }
}

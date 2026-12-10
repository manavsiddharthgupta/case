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

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func store(_ index: String) throws -> NotesStore {
        let now = Day("2026-11-27")!.at(hour: 14, in: calendar)
        return try NotesStore(folder: folder, index: folder.appending(path: index), calendar: calendar) { now }
    }

    @Test func aProjectAndAReminderComeBackAfterReopening() async throws {
        let notes = try store("notes.sqlite")
        let todo = try await notes.add("Send the invoice by Friday", project: "  PMS assistant ", reminder: "R-1")
        try await notes.add("Fixed the notch bug", project: "Case")
        try await notes.add("Read about Keycloak", source: .website, link: URL(string: "https://keycloak.org"))
        #expect(todo.project == "PMS assistant")

        let again = try store("fresh.sqlite")
        let entries = try #require(try await again.days(from: Day("2026-11-27")!, to: Day("2026-11-27")!).first?.entries)
        #expect(entries.map(\.project) == ["PMS assistant", "Case", nil])
        #expect(entries.map(\.source) == [.chat, .chat, .website])
        #expect(try await again.withReminders().map(\.text) == ["Send the invoice by Friday"])
    }

    @Test func aProjectKeepsTheCaseItWasFirstWrittenIn() async throws {
        let notes = try store("notes.sqlite")
        try await notes.add("The $5 plan is on Prod", project: "CartBook")
        let later = try await notes.add("Two-email flow done", project: "cartbook")
        #expect(later.project == "CartBook")
        let other = try await notes.add("Fixed the notch", project: "Case")
        #expect(try await notes.update(other.id) { $0.project = "CARTBOOK" }?.project == "CartBook")
        #expect(try await notes.update(other.id) { $0.project = "case" }?.project == "case", "its own old case doesn't count")
    }
}

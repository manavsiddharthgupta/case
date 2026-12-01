@testable import Capture
import Foundation
import Notes
import Testing

/// Finding a noted download again after the user moved, renamed, replaced, edited or deleted it.
struct FilePlacesTests {
    private let world = World()
    private let fileManager = FileManager.default

    /// Spotlight, played by a look through the test's own folders for files with that name.
    private var search: FilePlaces.Search {
        let root = world.root
        return { name in
            let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            return all.filter { $0.lastPathComponent == name }
        }
    }

    private func places() -> FilePlaces {
        FilePlaces(url: world.root.appending(path: "noted-files.json"), ledger: world.ledger, search: search)
    }

    private func folder(_ name: String) throws -> URL {
        let url = world.root.appending(path: name)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Notes an Airtel bill from Downloads, the way Case does, and gives back its note and where the note says it is.
    private func notedBill(_ places: FilePlaces, name: String = "airtel_bill.pdf") async throws -> (note: Entry, noted: URL) {
        try Sample.pdf(name, pages: ["Airtel Broadband\nAmount due Rs 649\nLate fee Rs 100"], in: world.downloads)
        await world.capturer(places: places).scan()
        let note = try #require(try await world.notesSaved().first)
        let path = try #require(note.file?.path)
        return (note, URL(filePath: path).standardizedFileURL)
    }

    @Test func aFileWhereItWasIsThere() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places)
        #expect(await places.find(note: note.id, noted: noted) == .there(noted))
    }

    @Test func aMovedAndRenamedFileIsFollowed() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places)
        let moved = try folder("Documents/Bills").appending(path: "Airtel Dec 2026.pdf")
        try fileManager.moveItem(at: noted, to: moved)
        #expect(await places.find(note: note.id, noted: noted) == .moved(moved.standardizedFileURL))
    }

    @Test func aFileMovedWithoutItsBookmarkIsFoundByNameAndContents() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places)
        // Copied, so the bookmark can't follow it, then the original deleted: only the name and contents are left.
        let elsewhere = try folder("Desktop").appending(path: noted.lastPathComponent)
        try fileManager.copyItem(at: noted, to: elsewhere)
        try fileManager.removeItem(at: noted)
        #expect(await places.find(note: note.id, noted: noted) == .moved(elsewhere.standardizedFileURL))
    }

    @Test func anotherFileWithTheSameNameIsNeverTaken() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places, name: "invoice.pdf")
        try fileManager.removeItem(at: noted)
        try Sample.pdf("invoice.pdf", pages: ["Old 2024 invoice\nRs 12,000"], in: try folder("Desktop"))
        #expect(await places.find(note: note.id, noted: noted) == .gone)
    }

    @Test func aNewerFileUnderTheSameNameIsSeenAsChanged() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places, name: "invoice.pdf")
        try fileManager.removeItem(at: noted)
        try Sample.pdf("invoice.pdf", pages: ["Airtel Broadband\nAmount due Rs 899, a newer bill"], in: world.downloads)
        #expect(await places.find(note: note.id, noted: noted) == .changed(noted))
    }

    @Test func aFileEditedWhereItIsIsSeenAsChanged() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places)
        let handle = try FileHandle(forWritingTo: noted)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("% signed".utf8))
        try handle.close()
        #expect(await places.find(note: note.id, noted: noted) == .changed(noted))
    }

    @Test func aFileInTheTrashIsGone() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places)
        let trash = try folder(".Trash").appending(path: noted.lastPathComponent)
        try fileManager.moveItem(at: noted, to: trash)
        #expect(await places.find(note: note.id, noted: noted) == .gone)
    }

    @Test func aDeletedFileIsGone() async throws {
        let places = places()
        let (note, noted) = try await notedBill(places)
        try fileManager.removeItem(at: noted)
        #expect(await places.find(note: note.id, noted: noted) == .gone)
    }

    @Test func bookmarksLastAcrossRestarts() async throws {
        let (note, noted) = try await notedBill(places())
        let moved = try folder("Documents").appending(path: "Airtel.pdf")
        try fileManager.moveItem(at: noted, to: moved)
        #expect(await places().find(note: note.id, noted: noted) == .moved(moved.standardizedFileURL), "a new FilePlaces reads the saved file")
    }

    @Test func aNoteFromBeforeBookmarksIsCheckedWithTheLedgersFingerprint() async throws {
        // Noted with no FilePlaces at all, as every download was before this.
        let (note, noted) = try await notedBill(FilePlaces(url: nil, ledger: nil))
        let elsewhere = try folder("Documents").appending(path: noted.lastPathComponent)
        try fileManager.moveItem(at: noted, to: elsewhere)
        try Sample.pdf(noted.lastPathComponent, pages: ["Someone else's bill"], in: try folder("Desktop"))
        #expect(await places().find(note: note.id, noted: noted) == .moved(elsewhere.standardizedFileURL))
    }

    @Test func undoForgetsTheFile() async throws {
        let places = places()
        let capturer = await world.capturer(places: places)
        try Sample.pdf("airtel_bill.pdf", pages: ["Airtel Broadband\nAmount due Rs 649"], in: world.downloads)
        await capturer.scan()
        let note = try #require(try await world.notesSaved().first)
        await capturer.undo(world.saved.map(\.file))
        let saved = try String(contentsOf: world.root.appending(path: "noted-files.json"), encoding: .utf8)
        #expect(!saved.contains(note.id))
    }
}

import Foundation
import Brain
import Notes
import Testing
@testable import Tools

/// What Claude gets when it reads a file in chat. Nothing asks first; only these numbers are held back.
struct FileSharingTests {
    @Test func aSalarySlipIsSharedWithItsNumbersHidden() {
        let slip = "Acme Pvt Ltd\nPAN ABCDE1234F\nAadhaar 2345 6789 0121\nA/c No: 50100123456789\nCard 4111 1111 1111 1111\nSSN 123-45-6789\nNet pay Rs 85,000"
        let reply = FileTools.shared(slip, from: "~/Documents/Salary slip.pdf")
        #expect(reply.hasPrefix("Numbers shown as ••• were hidden on purpose."))
        #expect(reply.contains("Text of ~/Documents/Salary slip.pdf:"))
        for kept in ["ABCDE1234F", "2345 6789 0121", "Net pay Rs 85,000", "••• 1111"] { #expect(reply.contains(kept)) }
        for hidden in ["50100123456789", "4111 1111 1111 1111", "123-45-6789"] { #expect(!reply.contains(hidden)) }
    }

    @Test func anEverydayFileComesAsItIs() {
        let reply = FileTools.shared("Rent agreement. Notice period two months.", from: "~/Documents/Lease.pdf")
        #expect(reply == "Text of ~/Documents/Lease.pdf:\n\nRent agreement. Notice period two months.")
    }

    @Test func passwordsAndNumbersAreBothExplained() {
        let reply = FileTools.shared("WiFi password: hunter2pass\nA/c 50100123456789", from: "~/a.txt")
        #expect(!reply.contains("hunter2pass") && !reply.contains("50100123456789"))
        #expect(reply.hasPrefix("Case hid 1 password or key value(s) in this file.\nNumbers shown as •••"))
    }

    @Test func longFilesComeInPartsWithNoRowCut() {
        let rows = (1 ... 2_000).map { "Paid to Shop \($0)  ₹\($0)  05 Oct 2026" }.joined(separator: "\n")
        let first = FileTools.shared(rows, from: "~/statement.pdf")
        #expect(first.hasPrefix("Text of ~/statement.pdf, part 1 of 3:"))
        #expect(first.hasSuffix("[End of part 1 of 3. Ask for part 2 for more.]"))
        let parts = (1 ... 3).map { FileTools.shared(rows, from: "~/statement.pdf", part: $0) }
        let shown = parts.flatMap { $0.split(separator: "\n") }.filter { $0.hasPrefix("Paid to") }
        #expect(shown.count == 2_000, "every row once, none split")
        #expect(FileTools.shared(rows, from: "~/s.pdf", part: 9).hasPrefix("Text of ~/s.pdf, part 3 of 3:"))
    }
}

/// Opening the file behind a note, when there's no file to open.
struct NotedFileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "noted-\(UUID().uuidString)")

    private func tools(_ notes: NotesStore) -> [String: Tool] {
        Dictionary(uniqueKeysWithValues: Toolbox.tools(notes: notes, reminders: nil) { _ in false }.map { ($0.name, $0) })
    }

    @Test func aGoneFileIsAnsweredFromItsNote() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = try NotesStore(folder: folder, index: nil)
        let gone = "case-gone-\(UUID().uuidString).pdf"
        let entry = try await notes.add("HDFC statement for October 2026", file: NoteFile(path: "~/Downloads/\(gone)"))
        let reply = try await #require(tools(notes)["read_noted_file"]).run(["id": .string(entry.id)])
        #expect(reply.isError)
        #expect(reply.text.contains("The file is gone") && reply.text.contains("HDFC statement for October 2026"))
    }

    @Test func aNoteWithNoFileSaysSo() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = try NotesStore(folder: folder, index: nil)
        let entry = try await notes.add("Priya's birthday is 4 March")
        let reply = try await #require(tools(notes)["read_noted_file"]).run(["id": .string(entry.id)])
        #expect(reply.isError && reply.text.contains("isn't about a file"))
    }
}

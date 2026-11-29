import Foundation
import Hands
import Testing

/// Text read on the Mac from each kind of file Capture handles.
final class ReadingTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "reading-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func pdfText() async throws {
        let url = try Sample.pdf("invoice.pdf", pages: ["Airtel Broadband Invoice\nAmount due Rs 649\nDue date 03 Dec 2026"], in: folder)
        let text = try await Files.text(of: url)
        #expect(text.contains("Amount due Rs 649"))
    }

    @Test func onlyTheFirstPages() async throws {
        let url = try Sample.pdf("long.pdf", pages: (1 ... 8).map { "Page number \($0)" }, in: folder)
        let text = try await Files.text(of: url, pages: 5)
        #expect(text.contains("Page number 5"))
        #expect(!text.contains("Page number 6"))
    }

    @Test func scannedPDFsAreReadLikePictures() async throws {
        let url = try Sample.scannedPDF("scan.pdf", "RECEIPT\nBlue Tokai Coffee\nTotal 420", in: folder)
        let text = try await Files.text(of: url)
        #expect(text.contains("Blue Tokai"))
        #expect(text.contains("420"))
    }

    @Test func wordsInAPicture() async throws {
        let url = try Sample.png("photo.png", "Swiggy order\nTotal 412", in: folder)
        let text = try await Files.text(of: url)
        #expect(text.localizedCaseInsensitiveContains("swiggy"))
    }

    @Test func aPictureWithNoWords() async throws {
        let url = try Sample.png("meme.png", nil, in: folder)
        await #expect(throws: Files.ReadError.self) { try await Files.text(of: url) }
    }

    @Test func aLockedPDF() async throws {
        let url = try Sample.pdf("statement.pdf", pages: ["HDFC Bank statement"], password: "01011990", in: folder)
        await #expect { try await Files.text(of: url) } throws: { error in
            if case Files.ReadError.locked = error { true } else { false }
        }
    }

    @Test func emailsAndSpreadsheetText() async throws {
        let email = try Sample.text("order.eml", "From: orders@amazon.in\nSubject: Your order\n\nTotal: Rs 2,999", in: folder)
        let csv = try Sample.text("spends.csv", "date,amount\n2026-11-01,450", in: folder)
        #expect(try await Files.text(of: email).contains("Rs 2,999"))
        #expect(try await Files.text(of: csv).contains("450"))
    }
}

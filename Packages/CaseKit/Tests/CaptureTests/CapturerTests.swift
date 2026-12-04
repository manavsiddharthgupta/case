@testable import Capture
import Foundation
import Notes
import Testing

/// One file at a time: what's saved, what's skipped, and what the notch hears.
struct CapturerTests {
    @Test func aBillBecomesARecord() async throws {
        let world = World()
        try Sample.pdf("Airtel invoice Nov.pdf", pages: ["Airtel Broadband\nAmount due Rs 649\nDue 03 Dec 2026"], in: world.downloads)
        await world.capturer().scan()

        let notes = try await world.notesSaved()
        #expect(notes.count == 1)
        #expect(notes.first?.record == Record(kind: "bill", happens: Day("2026-12-03"), amount: 649, currency: "INR", merchant: "Airtel", category: "bills"))
        #expect(notes.first?.source == "Downloads — Airtel invoice Nov.pdf")
        #expect(world.saved.map(\.title) == ["Airtel bill, due 3 Dec"])
        #expect(world.saved.first?.amount == "₹649")
        #expect(world.saved.first?.label == "Bill")
    }

    @Test func aPaperBecomesANoteAndAFlyerNothing() async throws {
        let world = World()
        try Sample.pdf("attention paper.pdf", pages: ["Attention Is All You Need\nAshish Vaswani"], in: world.downloads)
        try Sample.pdf("flyer.pdf", pages: ["Big Diwali sale! 50% off"], in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()

        let notes = try await world.notesSaved()
        #expect(notes.map(\.record) == [nil])
        #expect(world.saved.map(\.label) == ["Paper"])
        #expect(await capturer.outcome(of: world.downloads.appending(path: "flyer.pdf")) == .nothing)
    }

    @Test func theNoteSaysWhereTheFileIsAndNoCopyIsKept() async throws {
        let world = World()
        try Sample.pdf("Airtel invoice Nov.pdf", pages: ["Airtel Broadband\nAmount due Rs 649"], in: world.downloads)
        await world.capturer().scan()

        let note = try #require(try await world.notesSaved().first)
        #expect(note.file?.path.hasSuffix("/Downloads/Airtel invoice Nov.pdf") == true)
        #expect(note.file?.covers == nil)
        let kept = try FileManager.default.contentsOfDirectory(atPath: world.root.appending(path: "notes").path)
        #expect(kept.allSatisfy { $0.hasSuffix(".md") && !$0.contains("files") }, "only the daily note")
    }

    @Test func aStatementIsANoteWithTheDaysItCovers() async throws {
        let world = World()
        try Sample.pdf("gpay statement.pdf", pages: ["Google Pay\nTransactions 1 Aug 2026 - 31 Oct 2026"], in: world.downloads)
        await world.capturer().scan()

        let note = try #require(try await world.notesSaved().first)
        #expect(note.record == nil)
        #expect(note.file?.covers == Day("2026-08-01")! ... Day("2026-10-31")!)
        #expect(world.saved.map(\.label) == ["Statement"])
        #expect(try await world.notes.files(from: Day("2026-10-01"), to: Day("2026-10-31")).map(\.id) == [note.id])
    }

    @Test func aPeriodThatMakesNoSenseIsDroppedNotTheFile() async throws {
        let world = World()
        try Sample.text("backwards statement.txt", "Statement", in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        #expect(try await world.notesSaved().first?.file?.covers == nil)
        #expect(world.saved.count == 1)
    }

    @Test func picturesAndScansAreRead() async throws {
        let world = World()
        try Sample.png("receipt photo.png", "Blue Tokai\nTotal 420", in: world.downloads)
        try Sample.scannedPDF("scan of receipt.pdf", "Third Wave Coffee\nTotal 380", in: world.downloads)
        await world.capturer().scan()
        #expect(world.claude.calls == 2)
        #expect(world.claude.inputs.contains { $0.contains("Blue Tokai") })
        #expect(world.claude.inputs.contains { $0.contains("Third Wave") })
    }

    @Test func aLockedPDFIsMentionedOnce() async throws {
        let world = World()
        try Sample.pdf("HDFC statement.pdf", pages: ["Statement"], password: "01011990", in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        await capturer.scan()
        #expect(world.events == [.locked(name: "HDFC statement.pdf")])
        #expect(world.claude.calls == 0)
    }

    @Test func filesCaseCantReadAreSkippedQuietly() async throws {
        let world = World()
        try Data("%PDF-1.4 this is not really a pdf".utf8).write(to: world.downloads.appending(path: "broken.pdf"))
        try Sample.png("meme.png", nil, in: world.downloads)
        try Data().write(to: world.downloads.appending(path: "empty.txt"))
        let capturer = await world.capturer()
        await capturer.scan()
        #expect(world.events.isEmpty)
        #expect(world.claude.calls == 0)
        #expect(await capturer.outcome(of: world.downloads.appending(path: "meme.png")) == .unreadable)
    }

    @Test func otherKindsAndBigFilesAreNotOpened() async throws {
        let world = World()
        try Data("PK".utf8).write(to: world.downloads.appending(path: "photos.zip"))
        try Data("x".utf8).write(to: world.downloads.appending(path: "Setup.dmg"))
        let big = world.downloads.appending(path: "huge invoice.txt")
        FileManager.default.createFile(atPath: big.path, contents: Data("invoice".utf8))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: 21_000_000)
        try handle.close()
        await world.capturer().scan()
        #expect(world.claude.calls == 0)
    }

    @Test func foldersInDownloadsAreLeftAlone() async throws {
        let world = World()
        let unzipped = world.downloads.appending(path: "receipts")
        try FileManager.default.createDirectory(at: unzipped, withIntermediateDirectories: true)
        try Sample.text("invoice 1.txt", "Invoice Rs 100", in: unzipped)
        await world.capturer().scan()
        #expect(world.claude.calls == 0)
    }

    @Test func downloadsStillComingInWait() async throws {
        let world = World()
        let partial = try Sample.text("ticket.pdf.crdownload", "IndiGo ticket", in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        #expect(world.claude.calls == 0)

        try FileManager.default.moveItem(at: partial, to: world.downloads.appending(path: "ticket.txt"))
        await capturer.scan()
        #expect(world.saved.map(\.label) == ["Booking"])
    }

    @Test func aFileStillBeingWrittenIsReadOnceItSettles() async throws {
        let world = World()
        world.ahead = 0
        try Sample.text("invoice.txt", "Invoice Rs 649", in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        #expect(world.claude.calls == 0)
        world.ahead = 10
        await capturer.scan()
        #expect(world.claude.calls == 1)
    }

    @Test func theSameFileUnderAnotherNameIsReadOnce() async throws {
        let world = World()
        let first = try Sample.pdf("invoice.pdf", pages: ["Invoice Rs 649"], in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        try FileManager.default.copyItem(at: first, to: world.downloads.appending(path: "invoice (1).pdf"))
        await capturer.scan()
        await world.capturer().scan()
        #expect(world.claude.calls == 1)
        #expect(try await world.notesSaved().count == 1)
    }

    @Test func filesFromBeforeCaptureStartedAreLeftAlone() async throws {
        let world = World(startedEarlier: false)
        try Sample.text("old invoice.txt", "Invoice Rs 100", in: world.downloads)
        try await Task.sleep(for: .seconds(1.2))
        let capturer = await world.capturer(ahead: false)
        try await Task.sleep(for: .seconds(1.2))
        try Sample.text("new invoice.txt", "Invoice Rs 200", in: world.downloads)
        world.ahead = 10
        try await Task.sleep(for: .seconds(2.5))
        await capturer.scan()
        #expect(world.claude.inputs.map { $0.split(separator: "\n")[0] } == ["File name: new invoice.txt"])
    }

    @Test func secretsAndIDNumbersNeverReachClaude() async throws {
        let world = World()
        try Sample.text("invoice.txt", "Invoice for card 4111 1111 1111 1111\nWiFi password: hunter2pass\nTotal Rs 649", in: world.downloads)
        await world.capturer().scan()
        let seen = try #require(world.claude.inputs.first)
        #expect(!seen.contains("4111 1111 1111 1111"))
        #expect(seen.contains("••• 1111"))
        #expect(!seen.contains("hunter2pass"))
    }
}

/// Claude unreachable, odd answers, and Undo.
struct CaptureRecoveryTests {
    @Test func whenClaudeCantBeReachedItTriesAgainLater() async throws {
        let world = World()
        world.claude.failing = true
        try Sample.text("invoice.txt", "Invoice Rs 649", in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        #expect(await capturer.outcome(of: world.downloads.appending(path: "invoice.txt")) == .failed(tries: 1))
        #expect(world.saved.isEmpty)

        world.claude.failing = false
        await capturer.scan()
        #expect(world.saved.count == 1)
    }

    @Test func itGivesUpAfterFiveTries() async throws {
        let world = World()
        try Sample.text("garbled.txt", "Some text", in: world.downloads)
        let capturer = await world.capturer()
        for _ in 0 ..< 8 { await capturer.scan() }
        #expect(world.claude.calls == Ledger.mostTries)
        #expect(try await world.notesSaved().isEmpty)
    }

    @Test func undoForgetsTheNoteTheTextAndTheFile() async throws {
        let world = World()
        let ticket = try Sample.text("ticket.txt", "IndiGo e-ticket PNR X7K2LM Bengaluru to Delhi", in: world.downloads)
        let capturer = await world.capturer()
        await capturer.scan()
        #expect(try await world.notesSaved().count == 1)

        await capturer.undo(world.saved.map(\.file))
        #expect(try await world.notesSaved().isEmpty)
        #expect(try await world.notes.search("X7K2LM").isEmpty)
        #expect(await capturer.outcome(of: ticket) == .undone)

        try FileManager.default.copyItem(at: ticket, to: world.downloads.appending(path: "ticket again.txt"))
        await capturer.scan()
        await world.capturer().scan()
        #expect(world.claude.calls == 1)
        #expect(FileManager.default.fileExists(atPath: ticket.path))
    }
}

/// Pay, ID, bank and health papers are saved like any other file. Only bank account, card and social security
/// numbers are hidden; the rest, like a PAN, is left for Claude.
struct PrivateFileTests {
    @Test func aSalarySlipIsSavedStraightAway() async throws {
        let world = World()
        try Sample.text("Salary slip Nov.txt", """
            Acme Pvt Ltd
            PAN ABCDE1234F
            Salary credited to A/c No: 50100123456789
            Card 4111 1111 1111 1111, SSN 123-45-6789
            Net pay Rs 85,000
            """, in: world.downloads)
        await world.capturer().scan()

        #expect(try await world.notesSaved().first?.record?.kind == "income")
        #expect(world.saved.map(\.label) == ["Salary"])
        let seen = try #require(world.claude.inputs.first)
        #expect(seen.contains("ABCDE1234F"))
        for hidden in ["50100123456789", "4111 1111 1111 1111", "123-45-6789"] { #expect(!seen.contains(hidden)) }
    }
}

/// Pausing from the menu: files that arrive while paused are left alone for good.
struct PauseTests {
    /// The capture's clock is set to the real time while pausing and resuming, so the pause starts and ends when the
    /// files around it say they arrived; a second's wait keeps arrival times clear of it.
    private func atRealTime(_ world: World, _ change: () async -> Void) async throws {
        world.ahead = 0
        await change()
        world.ahead = 10
        try await Task.sleep(for: .seconds(1.1))
    }

    @Test func whilePausedNothingIsRead() async throws {
        let world = World()
        let capturer = await world.capturer()
        try await atRealTime(world) { await capturer.pause() }
        try Sample.pdf("Airtel invoice Nov.pdf", pages: ["Airtel Broadband\nAmount due Rs 649"], in: world.downloads)
        await capturer.scan()
        #expect(world.claude.calls == 0)
        #expect(await capturer.isPaused)
    }

    @Test func whatArrivedWhilePausedIsNeverReadButWhatComesAfterIs() async throws {
        let world = World()
        let capturer = await world.capturer()
        try await atRealTime(world) { await capturer.pause() }
        try Sample.pdf("private.pdf", pages: ["Airtel Broadband\nAmount due Rs 649"], in: world.downloads)
        try await atRealTime(world) { await capturer.resume() }
        try Sample.pdf("attention paper.pdf", pages: ["Attention Is All You Need"], in: world.downloads)
        await capturer.scan()
        #expect(world.claude.calls == 1)
        #expect(world.saved.map(\.label) == ["Paper"])
        #expect(await !capturer.isPaused)
    }

    @Test func aPauseLastsAcrossARestart() async throws {
        let world = World()
        try await atRealTime(world) { await world.capturer().pause() }
        let reopened = await world.capturer()
        #expect(await reopened.isPaused)
        try Sample.pdf("private.pdf", pages: ["Airtel Broadband\nAmount due Rs 649"], in: world.downloads)
        await reopened.scan()
        #expect(world.claude.calls == 0)
    }

    @Test func filesFromBeforeThePauseAreStillRead() async throws {
        let world = World()
        try Sample.pdf("Airtel invoice Nov.pdf", pages: ["Airtel Broadband\nAmount due Rs 649"], in: world.downloads)
        try await Task.sleep(for: .seconds(1.1))
        let capturer = await world.capturer()
        try await atRealTime(world) { await capturer.pause() }
        try await atRealTime(world) { await capturer.resume() }
        await capturer.scan()
        #expect(world.saved.map(\.label) == ["Bill"])
    }

    @Test func anOldLedgerWithoutPausesStillLoads() throws {
        let data = Data(#"{"since":0,"files":{}}"#.utf8)
        let ledger = try JSONDecoder().decode(Ledger.self, from: data)
        #expect(ledger.pausedSince == nil)
        #expect(!ledger.wasPaused(at: .now))
    }
}

/// The edges of a pause: its start and end, pausing twice, and resuming when nothing was paused.
struct PauseEdgeTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func ledger(pausedSince: Date? = nil, pauses: [DateInterval]? = nil) -> Ledger {
        var ledger = Ledger(since: .distantPast)
        ledger.pausedSince = pausedSince
        ledger.pauses = pauses
        return ledger
    }

    @Test func aFileThatArrivedTheMomentThePauseStartedIsLeftAlone() {
        #expect(ledger(pausedSince: start).wasPaused(at: start))
        #expect(!ledger(pausedSince: start).wasPaused(at: start - 1))
    }

    @Test func aPastPauseCoversItsWholeTimeAndNoMore() {
        let past = ledger(pauses: [DateInterval(start: start, duration: 60)])
        #expect(past.wasPaused(at: start))
        #expect(past.wasPaused(at: start + 30))
        #expect(past.wasPaused(at: start + 60))
        #expect(!past.wasPaused(at: start + 61))
        #expect(!past.wasPaused(at: start - 1))
    }

    @Test func manyPausesEachCount() {
        let many = ledger(pauses: [DateInterval(start: start, duration: 10), DateInterval(start: start + 100, duration: 10)])
        #expect(many.wasPaused(at: start + 105))
        #expect(!many.wasPaused(at: start + 50))
    }

    @Test func pausingTwiceKeepsTheFirstStart() async throws {
        let world = World()
        let capturer = await world.capturer()
        await capturer.pause()
        let first = await capturer.pausedSinceForTesting
        try await Task.sleep(for: .milliseconds(50))
        await capturer.pause()
        #expect(await capturer.pausedSinceForTesting == first)
    }

    @Test func resumingWhenNothingWasPausedChangesNothing() async {
        let world = World()
        let capturer = await world.capturer()
        await capturer.resume()
        #expect(await !capturer.isPaused)
        #expect(await capturer.pastPausesForTesting.isEmpty)
    }

    @Test func pauseAndResumeTwiceKeepsBothPauses() async {
        let world = World()
        let capturer = await world.capturer()
        await capturer.pause()
        await capturer.resume()
        await capturer.pause()
        await capturer.resume()
        #expect(await capturer.pastPausesForTesting.count == 2)
        #expect(await !capturer.isPaused)
    }
}

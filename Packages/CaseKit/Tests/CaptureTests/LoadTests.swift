@testable import Capture
import Foundation
import Testing

/// Lots of files at once, a restart half way, and files changing under Capture's feet.
struct LoadTests {
    @Test func fiveHundredFilesAtOnce() async throws {
        let world = World()
        world.claude.delay = .milliseconds(5)
        let kinds = ["invoice", "ticket", "paper", "flyer"]
        for number in 0 ..< 500 {
            try Sample.text("\(kinds[number % 4]) \(number).txt", "\(kinds[number % 4]) number \(number)", in: world.downloads)
        }
        let start = ContinuousClock.now
        await world.capturer().scan()
        let took = ContinuousClock.now - start

        #expect(world.claude.calls == 500, "each file read once")
        #expect(world.claude.mostAtOnce <= 2, "never more than two at a time")
        #expect(try await world.notesSaved().count == 375)
        #expect(world.saved.count == 375)
        print("  500 files: \(took), Claude at most \(world.claude.mostAtOnce) at a time")
    }

    @Test func aRestartPicksUpWhereItStopped() async throws {
        let world = World()
        for number in 0 ..< 30 { try Sample.text("invoice \(number).txt", "Invoice \(number)", in: world.downloads) }
        await world.capturer().scan()
        for number in 30 ..< 50 { try Sample.text("invoice \(number).txt", "Invoice \(number)", in: world.downloads) }
        await world.capturer().scan()
        #expect(world.claude.calls == 50)
        #expect(try await world.notesSaved().count == 50)
    }

    @Test func manyLooksAtOnceShareTheWork() async throws {
        let world = World()
        world.claude.delay = .milliseconds(20)
        for number in 0 ..< 40 { try Sample.text("invoice \(number).txt", "Invoice \(number)", in: world.downloads) }
        let capturer = await world.capturer()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 20 { group.addTask { await capturer.scan() } }
        }
        #expect(world.claude.calls == 40)
        #expect(try await world.notesSaved().count == 40)
    }

    @Test func filesDeletedWhileItReads() async throws {
        let world = World()
        world.claude.delay = .milliseconds(10)
        let urls = try (0 ..< 60).map { try Sample.text("invoice \($0).txt", "Invoice \($0)", in: world.downloads) }
        let capturer = await world.capturer()
        async let scanning: Void = capturer.scan()
        for url in urls.suffix(30) { try? FileManager.default.removeItem(at: url) }
        await scanning
        let read = world.claude.calls
        #expect(read >= 30 && read <= 60)
        #expect(try await world.notesSaved().count == read)
    }

    @Test func oneConcurrencyStillGetsThroughEverything() async throws {
        let world = World()
        for number in 0 ..< 25 { try Sample.text("paper \(number).txt", "Paper \(number)", in: world.downloads) }
        await world.capturer(concurrency: 1).scan()
        #expect(world.claude.mostAtOnce == 1)
        #expect(world.saved.count == 25)
    }
}

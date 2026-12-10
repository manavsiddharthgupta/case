import CaseCore
import Foundation
@testable import Notes
import Testing

private actor FakeEmbedder: Embedder {
    nonisolated let model: String
    nonisolated let closeEnough: Float = 0.5
    var isReady = true
    var delay: Duration = .zero
    private(set) var embedded: [String] = []

    private static let meanings = [
        ["flight", "lands", "land", "arrive", "arrives", "plane"],
        ["dinner", "eat", "lunch", "restaurant"],
        ["gym", "fitness", "workout"],
        ["holiday", "trip", "travelling", "goa"],
    ]
    private static let ignored: Set = ["when", "does", "the", "a", "at", "to", "for", "my", "did", "i", "we", "where", "stuff", "with"]

    init(model: String = "fake@1") { self.model = model }

    func set(ready: Bool) { isReady = ready }
    func set(delay: Duration) { self.delay = delay }

    func documents(_ texts: [String]) async -> [[Float]]? {
        guard isReady else { return nil }
        try? await Task.sleep(for: delay)
        embedded += texts
        return texts.map(Self.vector)
    }

    func query(_ text: String) async -> [Float]? {
        isReady ? Self.vector(text) : nil
    }

    private static func vector(_ text: String) -> [Float] {
        var vector = [Float](repeating: 0, count: meanings.count + 64)
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init) where !ignored.contains(word) {
            let slot = meanings.firstIndex { $0.contains(word) } ?? meanings.count + Int(word.utf8.reduce(5381) { ($0 &* 33) &+ UInt32($1) } % 64)
            vector[slot] += 1
        }
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? vector.map { $0 / length } : vector
    }
}

private final class Setup: @unchecked Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: "meaning-\(UUID().uuidString)")
    let embedder = FakeEmbedder()
    var calendar = Calendar(identifier: .gregorian)
    var now: Date
    lazy var store = makeStore(embedder)

    init() {
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        now = Day("2026-11-27")!.at(hour: 14, in: calendar)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func makeStore(_ embedder: any Embedder) -> NotesStore {
        try! NotesStore(folder: folder, index: folder.appending(path: "index.sqlite"), calendar: calendar, embedder: embedder) { [unowned self] in now }
    }

    func write(_ text: String, to name: String, modified: Date) throws {
        let url = folder.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }
}

struct MeaningSearchTests {
    @Test func findsNotesSaidInOtherWords() async throws {
        let setup = Setup()
        try await setup.store.add("Priya's flight lands at 6:30 pm")
        try await setup.store.add("Gym membership renewed")
        try await setup.store.add("Dinner at Toit with Rahul")
        await setup.store.embedMissing()

        #expect(try await setup.store.search("when does Priya arrive").first?.text == "Priya's flight lands at 6:30 pm")
        #expect(try await setup.store.search("fitness stuff").map(\.text) == ["Gym membership renewed"])
        #expect(try await setup.store.search("where did we eat").map(\.text) == ["Dinner at Toit with Rahul"])
    }

    @Test func aQuestionTheNotesCantAnswerFindsNothing() async throws {
        let setup = Setup()
        try await setup.store.add("Priya's flight lands at 6:30 pm")
        await setup.store.embedMissing()
        #expect(try await setup.store.search("passport number").isEmpty)
    }

    @Test func withoutTheModelItSearchesByWords() async throws {
        let setup = Setup()
        await setup.embedder.set(ready: false)
        try await setup.store.add("Priya's flight lands at 6:30 pm")
        await setup.store.embedMissing()
        #expect(try await setup.store.search("arrive").isEmpty)
        #expect(try await setup.store.search("flight").count == 1)

        await setup.embedder.set(ready: true)
        await setup.store.embedMissing()
        #expect(try await setup.store.search("arrive").count == 1)
    }

    @Test func savingDoesntWaitForTheFingerprint() async throws {
        let setup = Setup()
        await setup.embedder.set(delay: .seconds(2))
        let start = ContinuousClock.now
        try await setup.store.add("Priya's flight lands at 6:30 pm")
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(try await setup.store.search("flight").count == 1)
    }

    @Test func eachTextIsFingerprintedOnce() async throws {
        let setup = Setup()
        try await setup.store.add("Priya's flight lands at 6:30 pm")
        await setup.store.embedMissing()
        try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        await setup.store.embedMissing()
        #expect(await setup.embedder.embedded == ["Priya's flight lands at 6:30 pm", "Gym membership renewed"])
    }

    @Test func aNoteEditedByHandGetsANewFingerprint() async throws {
        let setup = Setup()
        try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        let url = setup.folder.appending(path: "2026-11-27.md")
        let edited = try String(contentsOf: url, encoding: .utf8).replacing("Gym membership renewed", with: "Dinner at Toit")
        try edited.write(to: url, atomically: true, encoding: .utf8)
        await setup.store.embedMissing()
        #expect(try await setup.store.search("fitness").isEmpty)
        #expect(try await setup.store.search("eat").map(\.text) == ["Dinner at Toit"])
    }

    @Test func aChangedNoteGetsANewFingerprint() async throws {
        let setup = Setup()
        let entry = try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        try await setup.store.update(entry.id) { $0.text = "Dinner at Toit" }
        var tries = 0
        while await !setup.embedder.embedded.contains("Dinner at Toit"), tries < 100 {
            tries += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await setup.embedder.embedded.contains("Dinner at Toit"))
    }

    @Test func aNewModelFingerprintsEverythingAgain() async throws {
        let setup = Setup()
        try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        let newer = FakeEmbedder(model: "fake@2")
        let store = setup.makeStore(newer)
        await store.embedMissing()
        #expect(await newer.embedded == ["Gym membership renewed"])
        #expect(try await store.search("fitness").count == 1)
    }

    @Test func meaningKeepsToTheDates() async throws {
        let setup = Setup()
        try await setup.store.add("Flight to Delhi")
        setup.now = Day("2026-11-29")!.at(hour: 10, in: setup.calendar)
        try await setup.store.add("Plane to Goa")
        await setup.store.embedMissing()
        #expect(try await setup.store.search("arrive", from: Day("2026-11-28")).map(\.text) == ["Plane to Goa"])
        #expect(try await setup.store.search("arrive", to: Day("2026-11-28")).map(\.text) == ["Flight to Delhi"])
    }
}

struct MeaningEdgeCaseTests {
    @Test func aRemovedNoteLeavesMeaningSearch() async throws {
        let setup = Setup()
        let gym = try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        _ = try await setup.store.remove(gym.id)
        #expect(try await setup.store.search("fitness").isEmpty)
        await setup.store.embedMissing()
        #expect(try await setup.store.fingerprintCounts() == (0, 0))
    }

    @Test func aLostIndexIsRebuiltWithItsFingerprints() async throws {
        let setup = Setup()
        try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        try FileManager.default.removeItem(at: setup.folder.appending(path: "index.sqlite"))
        let store = setup.makeStore(setup.embedder)
        await store.embedMissing()
        #expect(try await store.search("fitness").map(\.text) == ["Gym membership renewed"])
        #expect(try await store.fingerprintCounts() == (1, 0))
    }

    @Test func passwordsAreHiddenBeforeFingerprinting() async throws {
        let setup = Setup()
        try await setup.store.add("Office wifi password: hunter2pass")
        await setup.store.embedMissing()
        let embedded = await setup.embedder.embedded
        #expect(embedded.count == 1 && !embedded[0].contains("hunter2pass"))
        #expect(try await setup.store.search("hunter2pass").isEmpty)
    }

    @Test func manySavesAndSearchesAtOnce() async throws {
        let setup = Setup()
        let store = setup.store
        try await withThrowingTaskGroup(of: Void.self) { group in
            for number in 0 ..< 40 {
                group.addTask { try await store.add("Flight number \(number)") }
                group.addTask { _ = try await store.search("arrive") }
            }
            try await group.waitForAll()
        }
        await store.embedMissing()
        #expect(try await store.fingerprintCounts() == (40, 0))
        #expect(Set(await setup.embedder.embedded).count == 40)
        #expect(await setup.embedder.embedded.count == 40)
    }

    @Test func theSameTextTwiceSharesOneFingerprint() async throws {
        let setup = Setup()
        try await setup.store.add("Gym membership renewed")
        try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        #expect(await setup.embedder.embedded.count == 1)
        #expect(try await setup.store.search("fitness").count == 2)
    }

    @Test(arguments: ["", "   ", "???", "🙂", "\n"])
    func oddQuestionsFindNothingAndDontFail(question: String) async throws {
        let setup = Setup()
        try await setup.store.add("Gym membership renewed")
        await setup.store.embedMissing()
        #expect(try await setup.store.search(question).isEmpty)
    }

    @Test func aRewrittenSummaryReplacesItsFingerprint() async throws {
        let setup = Setup()
        try setup.write("# Thursday\n\n- 09:00 · Booked a cab\n", to: "2026-11-26.md", modified: setup.now - 7200)
        try setup.write("Spent the day travelling.", to: "2026-11-26.summary.md", modified: setup.now - 3600)
        await setup.store.embedMissing()
        try setup.write("Went to the gym.", to: "2026-11-26.summary.md", modified: setup.now - 1800)
        await setup.store.embedMissing()
        #expect(try await setup.store.search("trip").isEmpty)
        #expect(try await setup.store.search("workout").map(\.text) == ["Went to the gym."])
        #expect(try await setup.store.fingerprintCounts() == (2, 0))
    }
}

struct SummarySearchTests {
    @Test func daySummariesAreFoundByMeaning() async throws {
        let setup = Setup()
        let day = Day("2026-11-26")!
        try setup.write("# Thursday\n\n- 09:00 · Flight to Dabolim\n", to: "2026-11-26.md", modified: setup.now - 7200)
        try setup.write("Spent the day travelling.", to: "2026-11-26.summary.md", modified: setup.now - 3600)
        await setup.store.embedMissing()
        let found = try await setup.store.search("holiday")
        #expect(found == [.summary(day, "Spent the day travelling.")])
    }

    @Test func aStaleSummaryIsLeftOut() async throws {
        let setup = Setup()
        try setup.write("# Thursday\n\n- 09:00 · Booked a cab\n", to: "2026-11-26.md", modified: setup.now - 7200)
        try setup.write("Spent the day travelling.", to: "2026-11-26.summary.md", modified: setup.now - 3600)
        await setup.store.embedMissing()
        #expect(try await setup.store.search("trip").count == 1)

        try setup.write("# Thursday\n\n- 09:00 · Booked a cab\n- 21:00 · Paid the hotel\n", to: "2026-11-26.md", modified: setup.now)
        #expect(try await setup.store.search("trip").isEmpty)
    }
}

struct MergingTests {
    private func note(_ id: String) -> Found {
        .note(Entry(id: id, at: .now, text: id))
    }

    @Test func foundBothWaysComesFirst() {
        let merged = NotesStore.merged([([note("a"), note("b")], 1), ([note("c"), note("b")], 1)], limit: 10)
        #expect(merged.map(\.id) == ["b", "a", "c"])
    }

    @Test func aPartWordMatchCountsLessThanMeaning() {
        let merged = NotesStore.merged([([note("weak")], 0.5), ([note("close")], 1)], limit: 10)
        #expect(merged.map(\.id) == ["close", "weak"])
    }

    @Test func keepsToTheLimit() {
        #expect(NotesStore.merged([((0 ..< 30).map { note("\($0)") }, 1)], limit: 5).map(\.id) == ["0", "1", "2", "3", "4"])
    }
}

struct QuickSaveTests {
    @Test func aHandEditBetweenSavesIsStillPickedUp() async throws {
        let setup = Setup()
        try await setup.store.add("First")
        let url = setup.folder.appending(path: "2026-11-27.md")
        try (String(contentsOf: url, encoding: .utf8) + "- 15:00 · Typed by hand\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(5)], ofItemAtPath: url.path)
        try await setup.store.add("Second")
        let day = try await setup.store.days(from: Day("2026-11-27")!, to: Day("2026-11-27")!)
        #expect(Set(day.first?.entries.map(\.text) ?? []) == ["First", "Second", "Typed by hand"])
        #expect(try await setup.store.search("hand").count == 1)
    }

    @Test func manySavesStayFast() async throws {
        let setup = Setup()
        let start = ContinuousClock.now
        for number in 0 ..< 500 { try await setup.store.add("Note number \(number)") }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(try await setup.store.search("number 499").first?.text == "Note number 499")
    }
}

// MARK: - Later notes

extension MeaningSearchTests {
    private static func filler(_ setup: Setup) async throws {
        let words = ["apple", "banana", "cherry", "violin", "pencil", "rocket", "garden", "silver", "button", "candle", "forest",
                     "marble", "pepper", "quartz", "saddle", "tunnel", "velvet", "walnut", "yogurt", "zipper", "anchor", "bucket"]
        for (index, word) in words.enumerated() {
            try await setup.store.add("\(word) \(words[(index + 7) % words.count]) bought")
            setup.now += 60
        }
    }

    private static func note(_ setup: Setup, _ text: String) async throws -> Entry {
        setup.now += 60
        return try await setup.store.add(text)
    }

    @Test func aLaterNoteOnTheSameThingComesUnderTheOlderOne() async throws {
        let setup = Setup()
        let before = try await Self.note(setup, "Cartroute places table bug found")
        let task = try await Self.note(setup, "Fix the cartroute places table bug")
        try await Self.filler(setup)
        let fixed = try await Self.note(setup, "Cartroute places table bug is fixed")
        let trip = try await Self.note(setup, "Goa holiday booked")

        let later = try await setup.store.later(than: [task, trip])
        #expect(later[task.id] == [fixed])
        #expect(later[task.id]?.contains(before) == false)
        #expect(later[trip.id] == nil)
    }

    @Test func theNewestLaterNotesWinTheCap() async throws {
        let setup = Setup()
        let task = try await Self.note(setup, "Cartroute places table bug needs fixing")
        try await Self.filler(setup)
        let first = try await Self.note(setup, "Cartroute places table bug half fixed")
        let second = try await Self.note(setup, "Cartroute places table bug mostly fixed")
        let third = try await Self.note(setup, "Cartroute places table bug fully fixed")

        let later = try await setup.store.later(than: [task])
        #expect(later[task.id] == [third, second])
        #expect(later[task.id]?.contains(first) == false)
    }

    @Test func aLaterNoteAlreadyShownIsNotRepeated() async throws {
        let setup = Setup()
        let task = try await Self.note(setup, "Fix the cartroute places table bug")
        try await Self.filler(setup)
        let fixed = try await Self.note(setup, "Cartroute places table bug is fixed")

        #expect(try await setup.store.later(than: [task, fixed]).isEmpty)
    }

    @Test func aNoteSavedJustNowIsFound() async throws {
        let setup = Setup()
        let task = try await Self.note(setup, "Fix the cartroute places table bug")
        try await Self.filler(setup)
        await setup.store.embedMissing()
        let fixed = try await Self.note(setup, "Cartroute places table bug is fixed")

        #expect(try await setup.store.later(than: [task])[task.id] == [fixed])
    }

    @Test func withoutMeaningsThereAreNoLaterNotes() async throws {
        let setup = Setup()
        let plain = setup.makeStore(NoMeaning())
        let task = try await plain.add("Fix the cartroute places table bug")
        setup.now += 60
        try await plain.add("Cartroute places table bug is fixed")
        #expect(try await plain.later(than: [task]).isEmpty)

        let few = Setup()
        let early = try await Self.note(few, "Fix the cartroute places table bug")
        _ = try await Self.note(few, "Cartroute places table bug is fixed")
        #expect(try await few.store.later(than: [early]).isEmpty)
    }
}

private struct NoMeaning: Embedder {
    let model = "none@1"
    let closeEnough: Float = 0.5
    func documents(_ texts: [String]) async -> [[Float]]? { nil }
    func query(_ text: String) async -> [Float]? { nil }
}

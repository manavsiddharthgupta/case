import CaseCore
@testable import Embeddings
import Foundation
@testable import Notes
import Testing

extension LiveEmbeddingTests {
/// Harder questions and rough conditions, with the real model. Quality cases print ✓ or ✗ and where the answer
/// ranked; the rest must hold.
@Suite struct EdgeCaseTests {
    /// Notes that look alike, so the question has to pick the right one.
    static let lookalikes = [
        "x1": "Rahul's flight lands in Mumbai at 9 am on Monday",
        "x2": "Electricity bill ₹2,100 paid in October",
    ]

    static let cases: [(kind: String, question: String, answers: Set<String>)] = [
        ("typo", "when does priya arive", ["n1"]),
        ("typo", "dentst apointment", ["n7"]),
        ("typo", "electrcity bil", ["n12"]),
        ("number", "the ₹24,990 purchase", ["n8"]),
        ("number", "what costs 649", ["n20"]),
        ("date", "what's happening on 18 January", ["n21"]),
        ("date", "anything going out on the 7th", ["n23"]),
        ("one word", "car", ["n5", "n22", "n30"]),
        ("one word", "gym", ["n3"]),
        ("long question", "I was thinking about this evening and wanted to check, what time does my friend Priya's plane come in on Sunday", ["n1"]),
        ("Hindi script", "प्रिया की फ्लाइट कब पहुंचेगी", ["n1"]),
        ("Hindi script", "बिजली का बिल", ["n12", "h4"]),
        ("Hindi script", "दांत के डॉक्टर", ["n7"]),
        ("Hinglish spelling", "kal subha priya ko phone karna", ["h1"]),
        ("Hinglish spelling", "bijlee ka bill", ["h4", "n12"]),
        ("Hinglish spelling", "doodh lena", ["h2"]),
        ("lookalike", "when does Rahul arrive", ["x1"]),
        ("lookalike", "when is the electricity bill due", ["n12"]),
        ("negation", "which bills are still unpaid", ["n12", "h4", "n30"]),
    ]

    @Test func harderQuestions() async throws {
        let (store, ids) = try await SearchQualityTests.store(QwenEmbedder(), adding: Self.lookalikes)
        var byKind: [String: (asked: Int, first: Int, top3: Int)] = [:]
        for (kind, question, answers) in Self.cases {
            let found = try await store.search(question).compactMap { ids[$0.id] }
            let rank = found.firstIndex(where: answers.contains)
            print("  \(rank.map { $0 < 3 ? "✓" : "~" } ?? "✗") \(kind): \(question) → \(rank.map { "#\($0 + 1)" } ?? "not found")")
            byKind[kind, default: (0, 0, 0)].asked += 1
            if rank == 0 { byKind[kind]!.first += 1 }
            if let rank, rank < 3 { byKind[kind]!.top3 += 1 }
        }
        for (kind, score) in byKind.sorted(by: { $0.key < $1.key }) {
            print("  \(kind): \(score.first)/\(score.asked) first, \(score.top3)/\(score.asked) in the top 3")
        }
    }

    @Test func veryLongTextStillWorks() async throws {
        let embedder = QwenEmbedder()
        let long = "Notes from the Goa trip planning call. " + String(repeating: "We talked about hotels, flights and the budget. ", count: 400)
        let start = ContinuousClock.now
        let vectors = try #require(await embedder.documents([long, "Gym membership renewed"]))
        let question = try #require(await embedder.query(String(repeating: "when are we going to Goa? ", count: 300)))
        print("  a \(long.count)-character note and a \(300 * 26)-character question took \(ContinuousClock.now - start)")
        #expect(vectors.allSatisfy { $0.count == 1024 })
        #expect(zip(question, vectors[0]).reduce(0) { $0 + $1.0 * $1.1 } > zip(question, vectors[1]).reduce(0) { $0 + $1.0 * $1.1 })
    }

    @Test func twoThousandNotes() async throws {
        // Varied like real notes, but about other things than the questions, so none of them is also an answer.
        let people = ["Ankit", "Meera", "Arjun", "Sana", "Vikram", "Neha", "Kabir", "Isha", "Rohan", "Tara", "Dev", "Anya",
                      "the CA", "the design team", "Nikhil", "Farhan", "Zoya", "Aditya", "Pooja", "Sameer"]
        let things = ["roadmap review", "coffee", "hiring plan", "budget call", "design doc feedback", "code review", "1:1",
                      "bug triage", "demo prep", "tax filing", "badminton", "pricing discussion", "onboarding session",
                      "sprint planning", "podcast recording", "API design chat", "chess", "retro", "OKR check-in",
                      "analytics review", "accessibility audit", "brand review", "database migration", "guitar jam"]
        let places = ["at the office", "on Zoom", "at Blue Tokai", "in Koramangala", "at home", "on Google Meet", "near MG Road",
                      "at the club", "in HSR", "over the phone", "at WeWork", "in Indiranagar", "on Slack huddle"]
        let times = ["at 10 am", "at noon", "after lunch", "at 4 pm", "in the evening", "tomorrow", "next Monday", "on Friday"]
        let filler = (0 ..< 2000).map { number in
            let text = "\(things[number % things.count].prefix(1).uppercased() + things[number % things.count].dropFirst()) with "
                + "\(people[(number / things.count) % people.count]) \(places[(number / 7) % places.count]) \(times[(number / 3) % times.count])"
            return ("f\(number)", text)
        }
        // About 20 notes a day for 100 days, like a few months of real use.
        let folder = FileManager.default.temporaryDirectory.appending(path: "many-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let embedder = QwenEmbedder()
        let store = try NotesStore(folder: folder, index: nil, embedder: embedder) { clock.now }
        var ids: [String: String] = [:]
        let all = SearchQualityTests.notes.map { ($0.key, $0.value) } + filler
        let start = ContinuousClock.now
        for (number, (key, text)) in all.shuffled().enumerated() {
            if number % 20 == 0 { clock.now += 24 * 3600 }
            ids[try await store.add(text).id] = key
        }
        await store.embedMissing()
        let saved = ContinuousClock.now - start

        // Meaning search turned on for the first time over notes that already exist.
        let fresh = try NotesStore(folder: folder, index: nil, embedder: QwenEmbedder()) { clock.now }
        let backfillStart = ContinuousClock.now
        await fresh.embedMissing()
        let backfill = ContinuousClock.now - backfillStart

        var slowest = Duration.zero
        var (found, seen) = (0, 0)
        for (question, answers) in SearchQualityTests.questions {
            let searchStart = ContinuousClock.now
            let results = try await store.search(question).compactMap { ids[$0.id] }
            slowest = max(slowest, ContinuousClock.now - searchStart)
            if results.prefix(3).contains(where: answers.contains) { found += 1 }
            if results.contains(where: answers.contains) { seen += 1 } else { print("  not in the results: \(question)") }
        }
        print("  \(all.count) notes over 100 days: saved and fingerprinted in \(saved); fingerprinting them all from scratch \(backfill); "
              + "slowest search \(slowest); answers in the top 3: \(found)/\(SearchQualityTests.questions.count), "
              + "anywhere Claude sees: \(seen)/\(SearchQualityTests.questions.count)")
        #expect(try await store.fingerprintCounts().missing == 0)
        #expect(slowest < .seconds(1))
        #expect(seen * 100 >= SearchQualityTests.questions.count * 90)
        try? FileManager.default.removeItem(at: folder)
    }

    private final class Clock: @unchecked Sendable {
        var now = Date.now - 120 * 24 * 3600
    }

    @Test func aBrokenModelFileFallsBackToWords() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "broken-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: QwenEmbedder.Model.fourBit.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Paths.models.appending(path: QwenEmbedder.Model.fourBit.name), to: model)
        // Same size, so it looks downloaded, but it isn't valid.
        try Data(repeating: UInt8(ascii: "x"), count: 937).write(to: model.appending(path: "config.json"))
        let embedder = QwenEmbedder(in: folder)
        #expect(await embedder.isDownloaded)
        #expect(await embedder.query("hello") == nil)
        let store = try NotesStore(folder: folder.appending(path: "notes"), index: nil, embedder: embedder)
        try await store.add("Gym membership renewed")
        #expect(try await store.search("gym").count == 1)
        #expect(try await store.search("fitness").isEmpty)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func unloadingMidBatchDoesntLoseWork() async throws {
        let embedder = QwenEmbedder(idleTime: .milliseconds(1))
        let texts = (0 ..< 200).map { "Note number \($0) about the Goa trip" }
        let vectors = try #require(await embedder.documents(texts))
        #expect(vectors.count == 200)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await embedder.query("Goa")?.count == 1024)
    }
}
}

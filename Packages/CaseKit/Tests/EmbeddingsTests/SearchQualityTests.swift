import CaseCore
import Embeddings
import Foundation
import MLX
@testable import Notes
import Testing

/// Made-up notes shaped like real ones, and questions worded differently from them. It scores word search,
/// meaning search and both together, and prints the scores that set each model's `closeEnough`.
extension LiveEmbeddingTests {
@Suite struct SearchQualityTests {
    static let notes = [
        "n1": "Priya's flight from Bangalore lands in Delhi at 6:30 pm on Sunday",
        "n2": "Paid ₹1,299 Airtel postpaid bill for November",
        "n3": "Gym membership at Cult renewed for 3 months, ₹4,500",
        "n4": "Dinner at Toit with Rahul, ₹2,800 split two ways",
        "n5": "Car parked at level B2, pillar 14 at Phoenix mall",
        "n6": "Mom's birthday is on 14 December, get her a silk saree",
        "n7": "Dentist appointment Tuesday 4 pm at Smile Dental, Indiranagar",
        "n8": "Bought Sony WH-1000XM5 headphones on Amazon for ₹24,990",
        "n9": "Landlord wants ₹32,000 by the 5th of every month",
        "n10": "Office wifi is slow after 6 pm, use the hotspot",
        "n11": "Book IndiGo flight BLR to Goa for the Christmas trip",
        "n12": "Electricity bill ₹2,340 due on 3 December, BESCOM",
        "n13": "Read Atomic Habits chapter 4 before the book club on Saturday",
        "n14": "Ankit lent me ₹5,000, return it by month end",
        "n15": "Started taking vitamin D, one tablet every morning after breakfast",
        "n16": "Interview with Stripe on Thursday at 11 am, system design round",
        "n17": "Passport renewal appointment at PSK Koramangala on 9 December",
        "n18": "Laptop charger left at Third Wave Coffee, HSR",
        "n19": "Swiggy order of biryani from Meghana's, ₹640",
        "n20": "Netflix renews on the 20th, ₹649",
        "n21": "Sister's sangeet on 18 January in Jaipur",
        "n22": "Car service due at 30,000 km, Maruti Arena Whitefield",
        "n23": "SIP of ₹10,000 goes out on the 7th",
        "n24": "Team offsite is moved to February",
        "n25": "Ordered a standing desk from Featherlite, arrives next week",
        "n26": "Doctor said cut down on sugar, blood test again in 3 months",
        "n27": "Visa for Japan needs bank statements for 6 months",
        "n28": "Meera recommended the Huberman Lab episode on sleep",
        "n29": "Send the Q4 deck to Arjun by Friday",
        "n30": "Car insurance premium ₹14,200 due 28 December",
        "h1": "Kal subah Priya ko call karna hai about the flat",
        "h2": "Doodh aur bread lena hai ghar jaate time",
        "h3": "Rahul ka birthday 2 January ko hai, cake order karna",
        "h4": "Bijli ka bill bharna hai is hafte",
        "h5": "Mummy ki dawai khatam ho gayi, pharmacy se lena",
        "h6": "Plumber Sunday ko aayega bathroom ka nal theek karne",
    ]

    /// Each question and the notes that answer it.
    static let questions: [(String, Set<String>)] = [
        ("when does Priya arrive", ["n1"]),
        ("how much was my phone bill", ["n2"]),
        ("fitness subscription cost", ["n3"]),
        ("where did I eat with Rahul", ["n4"]),
        ("where is my car", ["n5"]),
        ("what gift should I get my mother", ["n6"]),
        ("when is my teeth checkup", ["n7"]),
        ("what earphones did I buy", ["n8"]),
        ("how much rent do I pay", ["n9"]),
        ("internet is bad in the evening at work", ["n10"]),
        ("holiday plans for christmas", ["n11"]),
        ("power bill due date", ["n12", "h4"]),
        ("which book for the reading group", ["n13"]),
        ("who do I owe money to", ["n14"]),
        ("what supplements am I taking", ["n15"]),
        ("job interview schedule", ["n16"]),
        ("travel document renewal", ["n17"]),
        ("where did I forget my charger", ["n18"]),
        ("food delivery spending", ["n19"]),
        ("streaming service renewal", ["n20"]),
        ("Japan trip paperwork", ["n27"]),
        ("family wedding", ["n21"]),
        ("vehicle maintenance", ["n22"]),
        ("monthly investment", ["n23"]),
        ("when is the work retreat", ["n24"]),
        ("furniture delivery", ["n25"]),
        ("health advice from the doctor", ["n26"]),
        ("podcast about sleep", ["n28"]),
        ("presentation for Arjun", ["n29"]),
        ("call Priya tomorrow morning", ["h1"]),
        ("groceries to buy on the way home", ["h2"]),
        ("Rahul's birthday", ["h3"]),
        ("mom's medicine", ["h5"]),
        ("when is the plumber coming", ["h6"]),
        ("Priya ka flight kab land karega", ["n1"]),
        ("gym ka kitna paisa diya", ["n3"]),
        ("car kahan park kiya", ["n5"]),
        ("dentist kab hai", ["n7"]),
    ]

    /// Questions none of the notes answer.
    static let unanswerable = [
        "what's my blood group", "when did I last go swimming", "how much did I spend on petrol",
        "what's my manager's name", "guitar lessons schedule", "when is my anniversary",
        "which shoes did I order", "pet vaccination date", "flight to London booking", "salary hike letter",
    ]

    /// A store holding the test notes, plus any extra, and each note's id mapped back to its key.
    static func store(_ embedder: (any Embedder)?, adding extra: [String: String] = [:]) async throws -> (NotesStore, [String: String]) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "quality-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NotesStore(folder: folder, index: nil, embedder: embedder)
        var ids: [String: String] = [:]
        for (key, text) in Self.notes.merging(extra) { $1 }.sorted(by: { $0.key < $1.key }) {
            ids[try await store.add(text).id] = key
        }
        await store.embedMissing()
        return (store, ids)
    }

    private func dot(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    private func percent(_ part: Int, _ whole: Int) -> String { "\(part * 100 / max(whole, 1))%" }

    /// 27 Nov 2026, 4-bit / 8-bit: meaning alone 94% / 94% in the top 3; 335 / 633 MB loaded; 15 / 11 ms a note.
    @Test func scores() async throws {
        let model = QwenEmbedder.Model.fourBit
        let embedder = QwenEmbedder(model)
        let keys = Self.notes.keys.sorted()

        let loadStart = ContinuousClock.now
        _ = await embedder.documents(["warm up"])
        let loadTime = ContinuousClock.now - loadStart
        let embedStart = ContinuousClock.now
        let vectors = try #require(await embedder.documents(keys.map { Self.notes[$0]! }))
        let perNote = (ContinuousClock.now - embedStart) / keys.count
        let byKey = Dictionary(uniqueKeysWithValues: zip(keys, vectors))

        // Meaning alone: where the answer ranks, and how close the best wrong guess is for unanswerable questions.
        var answerScores: [Float] = [], top1 = 0, top3 = 0
        // How far the best note stands out from a typical one.
        var margins = (answered: [Float](), unanswerable: [Float]())
        var queryTime = Duration.zero
        for (question, answers) in Self.questions {
            let start = ContinuousClock.now
            let vector = try #require(await embedder.query(question))
            queryTime += ContinuousClock.now - start
            let ranked = keys.map { ($0, dot(vector, byKey[$0]!)) }.sorted { $0.1 > $1.1 }
            if answers.contains(ranked[0].0) { top1 += 1 }
            if ranked.prefix(3).contains(where: { answers.contains($0.0) }) { top3 += 1 }
            answerScores.append(ranked.first { answers.contains($0.0) }!.1)
            margins.answered.append(ranked[0].1 - ranked[ranked.count / 2].1)
        }
        var nothingScores: [Float] = []
        for question in Self.unanswerable {
            let vector = try #require(await embedder.query(question))
            let scores = keys.map { dot(vector, byKey[$0]!) }.sorted(by: >)
            nothingScores.append(scores[0])
            margins.unanswerable.append(scores[0] - scores[scores.count / 2])
        }
        let sortedAnswers = answerScores.sorted(), sortedNothing = nothingScores.sorted()
        print("""
            [\(model.name)] load \(loadTime), \(perNote) a note, \(queryTime / Self.questions.count) a question, \
            GPU memory \(Memory.activeMemory / 1_000_000) MB
              meaning alone: top 1 \(percent(top1, Self.questions.count)), top 3 \(percent(top3, Self.questions.count))
              answer scores: lowest \(sortedAnswers.first!), 10th pct \(sortedAnswers[sortedAnswers.count / 10]), median \(sortedAnswers[sortedAnswers.count / 2])
              best wrong guess for unanswerable: highest \(sortedNothing.last!), median \(sortedNothing[sortedNothing.count / 2])
            """)
        let (m1, m2) = (margins.answered.sorted(), margins.unanswerable.sorted())
        print("  stand-out margin: answered lowest \(m1.first!), 10th pct \(m1[m1.count / 10]), median \(m1[m1.count / 2]); unanswerable highest \(m2.last!), median \(m2[m2.count / 2])")
        for cutoff in [Float(0.60), 0.64, 0.66, 0.68, 0.70, 0.72, 0.74] {
            let kept = answerScores.filter { $0 >= cutoff }.count
            let fooled = nothingScores.filter { $0 >= cutoff }.count
            print("  cutoff \(String(format: "%.2f", cutoff)): answers kept \(percent(kept, answerScores.count)), unanswerable fooled \(fooled)/\(nothingScores.count)")
        }
        await embedder.unload()
        print("  GPU memory after unloading \(Memory.activeMemory / 1_000_000) MB")
    }

    /// The whole search, words and meaning together, as Claude gets it.
    /// 27 Nov 2026, 4-bit / 8-bit: 84% / 86% first, 94% / 94% in the top 3; words alone 52% first, 63% in the top 3.
    @Test func searchAsClaudeSeesIt() async throws {
        let model = QwenEmbedder.Model.fourBit
        let (words, wordIDs) = try await Self.store(nil)
        let (both, bothIDs) = try await Self.store(QwenEmbedder(model))
        var hits = (words: (top1: 0, top3: 0), both: (top1: 0, top3: 0))
        var hinglish = (asked: 0, found: 0)
        for (question, answers) in Self.questions {
            let byWords = try await words.search(question).compactMap { wordIDs[$0.id] }
            let byBoth = try await both.search(question).compactMap { bothIDs[$0.id] }
            if byWords.first.map(answers.contains) == true { hits.words.top1 += 1 }
            if byWords.prefix(3).contains(where: answers.contains) { hits.words.top3 += 1 }
            if byBoth.first.map(answers.contains) == true { hits.both.top1 += 1 }
            if byBoth.prefix(3).contains(where: answers.contains) { hits.both.top3 += 1 }
            if answers.contains(where: { $0.hasPrefix("h") }) || ["kab", "kahan", "kitna"].contains(where: question.contains) {
                hinglish.asked += 1
                if byBoth.prefix(3).contains(where: answers.contains) { hinglish.found += 1 }
            }
        }
        // A shared word can still match; what counts is meaning adding nothing it made up.
        var emptyByMeaning = 0
        for question in Self.unanswerable {
            let byWords = Set(try await words.search(question).compactMap { wordIDs[$0.id] })
            let byBoth = Set(try await both.search(question).compactMap { bothIDs[$0.id] })
            if byBoth.isSubset(of: byWords) { emptyByMeaning += 1 }
        }
        let count = Self.questions.count
        print("""
            [\(model.name)] words only: top 1 \(percent(hits.words.top1, count)), top 3 \(percent(hits.words.top3, count))
              words + meaning: top 1 \(percent(hits.both.top1, count)), top 3 \(percent(hits.both.top3, count))
              Hinglish both ways: \(hinglish.found)/\(hinglish.asked) in the top 3
              unanswerable with no made-up meaning match: \(emptyByMeaning)/\(Self.unanswerable.count)
            """)
        #expect(hits.both.top3 * 100 >= count * 90)
        #expect(hinglish.found * 100 >= hinglish.asked * 90)
    }
}
}

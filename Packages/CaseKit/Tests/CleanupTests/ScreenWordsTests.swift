import Foundation
import CaseCore
@testable import Cleanup
import Testing

struct ScreenWordsTests {
    func terms(_ text: String) -> [String] {
        ScreenWords.extract(text, known: [])
    }

    @Test func aNameMidSentenceIsKeptAndOrdinaryWordsAreNot() {
        #expect(terms("We store vectors in Qdrant, not a quadrant. It is fast.") == ["Qdrant"])
    }

    @Test func aCapitalOnlyAtASentenceStartIsDropped() {
        #expect(terms("Qdrant is a vector database. The database stores vectors.").isEmpty)
        #expect(terms("Loading\nQdrant").isEmpty)
    }

    @Test func mixedCaseAcronymsAndDigitsAreKept() {
        #expect(terms("PostgreSQL and OpenCode ship gpt4o through the API for iPhone.") == ["PostgreSQL", "OpenCode", "gpt4o", "API", "iPhone"])
        #expect(terms("Use AI in the UI with the API.") == ["AI", "UI", "API"])
    }

    @Test func windowLabelsAndLogLevelsAreNotTerms() {
        #expect(terms("Open the Settings window and search Recent files. File Edit View Help. New Save Close Share More Today Home Sidebar.").isEmpty)
        #expect(terms("Use INFO, DEBUG, ERROR, WARN, TODO, FIXME, NOTE, TRACE.").isEmpty)
    }

    @Test func longAllCapsWordsAreNotTerms() {
        #expect(terms("Use WARNING here. Then DEPRECATED and CHANGELOG follow.").isEmpty)
        #expect(terms("Use NVIDIA with PostgreSQL.") == ["NVIDIA", "PostgreSQL"])
    }

    @Test(arguments: ["353ad51d", "cafe2", "deadbeef2", "2nd", "10am", "5pm", "100ms", "3x", "1080p", "v2", "v10", "abc123",
                      "aB3xY9zQ7wE1rT5", "123456"])
    func hashesOrdinalsTimesAndUnitsAreNotTerms(_ token: String) {
        #expect(terms("Use \(token) here.").isEmpty)
    }

    @Test(arguments: ["gpt4o", "Qwen3", "ES2015", "GPT4"])
    func namesWithDigitsAreTerms(_ token: String) {
        #expect(terms("Use \(token) here.") == [token])
    }

    @Test func theMostFrequentComesFirst() {
        #expect(terms("Use Qdrant here. Then OpenCode calls Qdrant again.") == ["Qdrant", "OpenCode"])
    }

    @Test func englishInsideChineseText() {
        #expect(terms("在Cargo.toml和Node.js里修复OpenCode的PR，调用gpt-4o和tree-sitter以及Claude")
            == ["Cargo.toml", "Node.js", "OpenCode", "PR", "gpt-4o", "tree-sitter", "Claude"])
    }

    @Test func innerPunctuationStays() {
        #expect(terms("We run Node.js and call gpt-4o, not my_variable.") == ["Node.js", "gpt-4o"])
        #expect(terms("Use Node.js.") == ["Node.js"])
    }

    @Test func technicalKebabCaseIsKept() {
        #expect(terms("Install react-query, date-fns, and tree-sitter for the well-known, up-to-date real-time set-up.")
            == ["react-query", "date-fns", "tree-sitter"])
        for prose in ["end-to-end", "long-term", "high-level", "read-only", "follow-up", "twenty-five", "self-hosted",
                      "non-blocking", "client-side", "type-safe"] {
            #expect(terms("Use \(prose) here.").isEmpty, "\(prose)")
        }
    }

    @Test func shortSavedWordsOnScreenAreCorroborated() {
        let saved = [VocabularyEntry(term: "git"), VocabularyEntry(term: "Jest"), VocabularyEntry(term: "OpenCode")]
        #expect(ScreenWords.terms(documents: [], text: "Run git status and OpenCode before the Jest suite.", saved: saved) == ["Jest", "git"])
        #expect(ScreenWords.terms(documents: [], text: "Everything is clean today.", saved: saved).isEmpty)
    }

    @Test func documentNamesLoseTheirPathsAndComeFirst() {
        #expect(ScreenWords.documentName("file:///workspace/project/src/QwenDecoder.tsx?line=12#top") == "QwenDecoder.tsx")
        #expect(ScreenWords.documentName("/workspace/project/src/My%20Component.wgsl") == "My Component.wgsl")
        #expect(ScreenWords.documentName("   ") == nil)
        #expect(ScreenWords.documentName("12345") == nil)
        #expect(ScreenWords.terms(documents: ["QdrantStore.tsx", "Untitled.txt"], text: " Run the sql migration with ssh. ", saved: [])
            == ["QdrantStore", "tsx", "sql", "ssh"])
    }

    @Test func shortEnglishWordsNeverCount() {
        #expect(terms("Press Key or View Log in the Top Bar, then Run Set and Add New Job to the Map Box.").isEmpty)
        #expect(terms("Check NaN handling in tsx, sql, ssh, jwt, mcp, cli, sdk, orm, dom, and ast.")
            == ["NaN", "tsx", "sql", "ssh", "jwt", "mcp", "cli", "sdk", "orm", "dom", "ast"])
    }

    @Test func savedWordsDoNotTakeScreenSlots() {
        var saved = (0..<140).map { VocabularyEntry(term: "SavedTerm\($0)") }
        saved.append(VocabularyEntry(term: "Abattoir", soundsLike: ["a bat war"]))
        #expect(ScreenWords.terms(documents: [], text: "Deploy Abattoir and Qdrant now.", saved: saved) == ["Qdrant"])
    }

    @Test func oneTermOnceInItsFirstSpelling() {
        #expect(terms("Use Qdrant. Later QDRANT and Qdrant stay.") == ["Qdrant"])
    }

    @Test func theListStopsAtTheCap() {
        let text = (0..<(ScreenWords.maxTerms + 6)).map { "uses Term\($0) here. " }.joined()
        let found = terms(text)
        #expect(found.count == ScreenWords.maxTerms)
        #expect(found.first == "Term0")
        #expect(found.last == "Term23")
    }

    @Test func knownTermsAreLeftOut() {
        #expect(ScreenWords.extract("We use Qdrant and OpenCode, plus PostgreSQL.", known: ["qdrant", "OPENCODE"]) == ["PostgreSQL"])
    }

    @Test func aLongWordIsNotATerm() {
        #expect(terms("We call Supercalifragilisticexpialidocious\(String(repeating: "x", count: 4)) now.").isEmpty)
    }
}

struct VocabularyTests {
    @Test func addingTheSameWordInAnotherCaseMergesItsSpellings() throws {
        var list: [VocabularyEntry] = []
        #expect(try Vocabulary.add("OpenCode", soundsLike: ["open code"], to: &list))
        #expect(try Vocabulary.add("opencode", soundsLike: ["Open Code", "oh pen code", "OpenCode"], to: &list))
        #expect(list == [VocabularyEntry(term: "OpenCode", soundsLike: ["open code", "oh pen code"])])
        #expect(try !Vocabulary.add("OPENCODE", to: &list))
    }

    @Test func spacesAreTidied() throws {
        var list: [VocabularyEntry] = []
        try Vocabulary.add("  Open   Code ", soundsLike: Vocabulary.parseSoundsLike(" open  code ,, oh  pen code , opin code "), to: &list)
        #expect(list == [VocabularyEntry(term: "Open Code", soundsLike: ["oh pen code", "opin code"])])
    }

    @Test func limitsAreKept() {
        var list: [VocabularyEntry] = []
        #expect(throws: Vocabulary.Problem.empty) { try Vocabulary.add("   ", to: &list) }
        let long = String(repeating: "a", count: Vocabulary.maxTermCharacters + 1)
        #expect(throws: Vocabulary.Problem.tooLong(long)) { try Vocabulary.add(long, to: &list) }
        let spellings = (0...Vocabulary.maxSoundsLike).map { "spelling \($0)" }
        #expect(throws: Vocabulary.Problem.tooManySpellings) { try Vocabulary.add("Word", soundsLike: spellings, to: &list) }
        var full = (0..<Vocabulary.maxEntries).map { VocabularyEntry(term: "Word\($0)") }
        #expect(throws: Vocabulary.Problem.full) { try Vocabulary.add("Another", to: &full) }
        #expect(list.isEmpty)
    }

    @Test func editingKeepsThePlaceOrMergesIntoAnExistingWord() throws {
        var list = [VocabularyEntry(term: "Alpha"), VocabularyEntry(term: "Bravo"), VocabularyEntry(term: "Charlie", soundsLike: ["charley"])]
        try Vocabulary.replace(list[1], with: "Beta", soundsLike: ["bayta"], in: &list)
        #expect(list.map(\.term) == ["Alpha", "Beta", "Charlie"])
        try Vocabulary.replace(list[0], with: "charlie", soundsLike: ["char lee"], in: &list)
        #expect(list == [VocabularyEntry(term: "Beta", soundsLike: ["bayta"]), VocabularyEntry(term: "Charlie", soundsLike: ["charley", "char lee"])])
        #expect(throws: Vocabulary.Problem.empty) { try Vocabulary.replace(list[0], with: " ", soundsLike: [], in: &list) }
        #expect(list.count == 2)
    }

    @Test func savedWordsComeBeforeScreenWords() {
        let merged = Vocabulary.addingScreenWords(["QDRANT", " Node.js ", ""], after: [VocabularyEntry(term: "Qdrant"), VocabularyEntry(term: "qdrant")])
        #expect(merged.map(\.term) == ["Qdrant", "Node.js"])
    }

    @Test func savesAndLoads() throws {
        let file = URL.temporaryDirectory.appending(path: "vocabulary-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let list = [VocabularyEntry(term: "Deepans", soundsLike: ["Devans"])]
        try Vocabulary.save(list, to: file)
        #expect(Vocabulary.load(from: file) == list)
    }
}

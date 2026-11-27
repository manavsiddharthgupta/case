import Foundation
@testable import Hands
import Testing

struct FileSearchTests {
    @Test func everyWordMustMatchTheNameOrText() {
        let query = FileSearch.query(for: .init(text: "rent  agreement"))
        #expect(query == #"(kMDItemFSName == "*rent*"cd || kMDItemTextContent == "rent*"cdw) && "#
            + #"(kMDItemFSName == "*agreement*"cd || kMDItemTextContent == "agreement*"cdw)"#)
    }

    @Test func theNameSearchLeavesOutTheText() {
        #expect(FileSearch.query(for: .init(text: "rent"), namesOnly: true) == #"kMDItemFSName == "*rent*"cd"#)
    }

    @Test func wordsCannotBreakOutOfTheQuery() {
        #expect(FileSearch.escaped(#"a"b*c\"#) == #"a\"b\*c\\"#)
        #expect(!FileSearch.query(for: .init(text: #"x" || kMDItemFSName == "*"#)).contains(#"x" ||"#))
    }

    @Test func kindAndDaysNarrowTheSearch() {
        let query = FileSearch.query(for: .init(text: "", kind: .pdf, withinDays: 7))
        #expect(query == #"kMDItemContentTypeTree == "com.adobe.pdf" && kMDItemFSContentChangeDate >= $time.today(-7)"#)
        #expect(FileSearch.query(for: .init(text: "")) == #"kMDItemFSName == "*""#)
    }

    @Test func documentsComeBeforeCodeAndData() {
        let hits = [
            FileSearch.Hit(url: URL(filePath: "/a/NAYAK RESUME.json"), changed: .now),
            FileSearch.Hit(url: URL(filePath: "/a/billing.test.ts"), changed: .now),
            FileSearch.Hit(url: URL(filePath: "/a/Manav Gupta updated.pdf"), changed: Date(timeIntervalSince1970: 0)),
        ]
        let names = FileSearch.rank(hits, words: ["resume"]).map(\.url.lastPathComponent)
        #expect(names == ["Manav Gupta updated.pdf", "NAYAK RESUME.json", "billing.test.ts"])
    }

    @Test func fillerWordsAreDropped() {
        #expect(FileSearch.Request(text: "find my resume").words == ["resume"])
        #expect(FileSearch.Request(text: "my").words == ["my"])
    }

    @Test func namesWithMoreWordsComeFirstThenTheNewest() {
        let old = Date(timeIntervalSince1970: 0), new = Date.now
        let hits = [
            FileSearch.Hit(url: URL(filePath: "/a/notes.txt"), changed: new),
            FileSearch.Hit(url: URL(filePath: "/a/rent.pdf"), changed: old),
            FileSearch.Hit(url: URL(filePath: "/a/Rent agreement.pdf"), changed: old),
            FileSearch.Hit(url: URL(filePath: "/a/rent receipt.pdf"), changed: new),
        ]
        let names = FileSearch.rank(hits, words: ["rent", "agreement"]).map(\.url.lastPathComponent)
        #expect(names == ["Rent agreement.pdf", "rent receipt.pdf", "rent.pdf", "notes.txt"])
    }
}

/// Searches this Mac for real. Run with CASE_LIVE=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil))
struct LiveFileSearchTests {
    @Test func searchSkipsDependenciesAndIsQuick() async {
        let clock = ContinuousClock()
        var result: FileSearch.Result?
        let elapsed = await clock.measure { result = await FileSearch.run(.init(text: "invoice")) }
        let files = result?.files ?? []
        print("Found \(files.count) in \(elapsed), \(result?.hiddenAsPrivate ?? 0) private:")
        files.forEach { print(" ", $0.url.path, "|", $0.kind, "| name:", $0.matchedName) }
        #expect(files.allSatisfy { !$0.url.path.contains("node_modules") })
        #expect(elapsed < .seconds(3))
    }
}

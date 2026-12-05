@testable import Cleanup
import Foundation
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_CLEANUP"] != nil), .serialized)
struct LiveSpeechCleanupTests {
    private func install() async throws {
        let artifact = CleanupV3ModelStore.taggerV3MacOS
        guard !CleanupV3ModelStore.isInstalled(in: CleanupV3ModelStore.defaultDirectory, requirePin: true) else { return }
        try CleanupV3ModelStore.prepareModelsDirectory()
        let folder = try await CleanupV3ModelStore.installFolder(artifact: artifact, modelsDir: CleanupV3ModelStore.modelsDirectory) {
            try await CleanupV3ModelStore.fetchArchive(artifact: artifact, to: $0)
        }
        _ = try CleanupV3ModelStore.resolveCompiledModelURL(in: folder)
    }

    @Test func comparesWithHexsPreviousTagger() async throws {
        try await install()
        CleanupV3Engine.shared.prepare()
        while !CleanupV3Engine.shared.isLoaded { try await Task.sleep(for: .milliseconds(100)) }
        struct Recorded: Decodable { struct Case: Decodable { let text: String; let cleaned: String }; let cases: [Case] }
        let url = try #require(Bundle.module.url(forResource: "model-parity", withExtension: "json", subdirectory: "Fixtures"))
        let recorded = try JSONDecoder().decode(Recorded.self, from: Data(contentsOf: url))
        var same = 0
        for item in recorded.cases {
            let cleaned = await CleanupV3Engine.shared.clean(item.text, engine: .undecided, style: .polished, protectedTerms: [])
            if cleaned == item.cleaned { same += 1 } else { print("DIFF    \(item.text)\n  hex   \(item.cleaned)\n  case  \(cleaned ?? "nil")") }
        }
        print("SAME    \(same) of \(recorded.cases.count)")
    }

    @Test func tokenizesAsHexDid() async throws {
        try await install()
        let tokenizer = try BpeTokenizer.fromJSON(Data(contentsOf: CleanupV3ModelStore.defaultDirectory.appending(path: "tokenizer.json")))
        struct Recorded: Decodable {
            struct Case: Decodable { let words: [String]; let input_ids: [Int32]; let first: [Int] }
            let cases: [Case]
        }
        let url = try #require(Bundle.module.url(forResource: "model-parity", withExtension: "json", subdirectory: "Fixtures"))
        for item in try JSONDecoder().decode(Recorded.self, from: Data(contentsOf: url)).cases {
            let window = try #require(tokenizer.overlapping(words: item.words).first)
            #expect(window.inputIDs == item.input_ids, "\(item.words)")
            #expect(window.firstTokenPositions == item.first, "\(item.words)")
        }
    }

    @Test func cleansWhatWasSaid() async throws {
        try await install()
        #expect(SpeechCleanup.isInstalled)
        CleanupV3Engine.shared.prepare()
        while !CleanupV3Engine.shared.isLoaded { try await Task.sleep(for: .milliseconds(100)) }

        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_CLEANUP"]!)
        let said = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
            .map { try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: $0))) }
        let answers = ["yes", "yeah do it", "no", "no no", "uh yes", "no wait", "yes, no wait", "yes no wait", "yes actually no", "yeah no", "okay wait"]
        for heard in said.compactMap({ $0["parakeet"] }) + ["um so i was going to send the notes at two thirty actually lets meet tomorrow", "what does a comma do"] + answers {
            let began = Date()
            let cleaned = await SpeechCleanup.clean(heard, heardBy: .parakeet, language: "en")
            print(String(format: "HEARD   %@\nCLEANED %@ (%.0f ms)\n", heard, cleaned, Date().timeIntervalSince(began) * 1000))
            #expect(!cleaned.lowercased().contains(" uh "))
        }
        #expect(await SpeechCleanup.clean("um yes", heardBy: .parakeet, language: "hi-IN") == "um yes", "English only")
    }
}

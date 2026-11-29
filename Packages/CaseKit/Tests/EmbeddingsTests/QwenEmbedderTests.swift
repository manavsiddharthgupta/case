import CaseCore
@testable import Embeddings
import Foundation
import MLX
import Testing

/// These run the real model, so they need it downloaded, and run one at a time so memory readings are fair:
/// `TEST_RUNNER_CASE_LIVE=1 xcodebuild test -scheme CaseKit -destination platform=macOS -only-testing:EmbeddingsTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil), .serialized)
enum LiveEmbeddingTests {}

extension LiveEmbeddingTests {
@Suite struct QwenEmbedderTests {
    private func dot(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    @Test func closeMeaningsScoreHigher() async throws {
        let embedder = QwenEmbedder()
        #expect(await embedder.isDownloaded)
        let notes = try #require(await embedder.documents(["Priya's flight lands at 6:30 pm", "Gym membership renewed"]))
        let question = try #require(await embedder.query("when does Priya arrive"))
        #expect(notes.count == 2 && question.count == 1024)
        #expect(abs(dot(question, question) - 1) < 0.01)
        let (flight, gym) = (dot(question, notes[0]), dot(question, notes[1]))
        #expect(flight > gym + 0.1)
    }

    /// Not bit for bit: MLX picks different matrix kernels for different batch sizes (0.9975 measured).
    @Test func aBatchGivesTheSameVectorsAsOneAtATime() async throws {
        let embedder = QwenEmbedder()
        let texts = ["short", "a much longer note about paying the Airtel bill before the due date on Friday"]
        let together = try #require(await embedder.documents(texts))
        for (text, vector) in zip(texts, together) {
            let alone = try #require(await embedder.documents([text])?.first)
            #expect(dot(alone, vector) > 0.99)
        }
    }

    @Test func searchesAtTheSameMomentLoadItOnce() async throws {
        let embedder = QwenEmbedder()
        await embedder.unload()
        let before = Memory.activeMemory
        Memory.peakMemory = 0
        _ = await embedder.query("one")
        let single = Memory.peakMemory - before
        await embedder.unload()
        Memory.peakMemory = 0
        async let first = embedder.query("one")
        async let second = embedder.query("two")
        _ = await (first, second)
        let together = Memory.peakMemory - before
        print("peak above start: one search \(single / 1_000_000) MB, two at once \(together / 1_000_000) MB")
        #expect(together < single + single / 4)
        await embedder.unload()
    }

    /// The download a new user gets: a few files missing, fetched from Hugging Face at the pinned build.
    @Test func downloadsWhatsMissing() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "models-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: QwenEmbedder.Model.fourBit.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Paths.models.appending(path: QwenEmbedder.Model.fourBit.name), to: model)
        for name in ["config.json", "tokenizer_config.json", "model.safetensors.index.json"] {
            try FileManager.default.removeItem(at: model.appending(path: name))
        }
        let embedder = QwenEmbedder(in: folder)
        #expect(await !embedder.isDownloaded)
        #expect(await embedder.query("hello") == nil)
        #expect(await embedder.prepare())
        #expect(await embedder.isDownloaded)
        #expect(await embedder.query("hello")?.count == 1024)
        await embedder.unload()
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aFailedDownloadLeavesNoHalfFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "models-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = QwenEmbedder.Model(name: "Qwen3-Embedding-0.6B-4bit-DWQ", revision: String(repeating: "0", count: 40),
                                         files: ["config.json": 937], closeEnough: 0.62)
        let embedder = QwenEmbedder(missing, in: folder)
        #expect(await !embedder.prepare())
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "\(missing.name)/config.json").path))
    }

    @Test func withoutTheModelItAnswersAtOnce() async {
        let embedder = QwenEmbedder(in: FileManager.default.temporaryDirectory.appending(path: "no-model-\(UUID())"))
        let start = ContinuousClock.now
        #expect(await embedder.query("hello") == nil)
        #expect(ContinuousClock.now - start < .milliseconds(100))
    }

    @Test func unloadingGivesTheMemoryBack() async throws {
        let embedder = QwenEmbedder(idleTime: .milliseconds(300))
        await embedder.unload()
        let before = Memory.activeMemory
        _ = await embedder.query("hello")
        #expect(await embedder.isLoaded)
        let loaded = Memory.activeMemory
        try await Task.sleep(for: .seconds(1))
        #expect(await !embedder.isLoaded)
        let after = Memory.activeMemory
        print("GPU memory: \(before / 1_000_000) MB before, \(loaded / 1_000_000) MB loaded, \(after / 1_000_000) MB after quiet")
        #expect(loaded - before > 300_000_000)
        #expect(after - before < 50_000_000)
    }
}
}

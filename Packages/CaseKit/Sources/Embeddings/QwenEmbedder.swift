import CaseCore
import Foundation
import MLX
import MLXEmbedders
import MLXLMCommon
import Tokenizers

/// Qwen3-Embedding on the Mac, through MLX. It downloads itself the first time, loads when it's
/// needed, and gives its memory back after a few quiet minutes.
public actor QwenEmbedder: Embedder {
    public struct Model: Sendable {
        public let name: String
        /// A fixed build, so every vector ever stored comes from the same weights.
        let revision: String
        /// Each file and its size in bytes, which tells a finished download from a broken one.
        let files: [String: Int]
        /// Every answer in SearchQualityTests scored above it. Unrelated notes can too, so it only drops
        /// what's clearly off; Claude decides whether what's left answers the question.
        let closeEnough: Float

        public static let fourBit = Model(name: "Qwen3-Embedding-0.6B-4bit-DWQ", revision: "6c3ae70858513f1a78e9cdca3cae330d9075cd2a",
                                          files: tokenizer.merging(["config.json": 937, "model.safetensors.index.json": 49770,
                                                                    "model.safetensors": 335_296_756]) { $1 },
                                          closeEnough: 0.62)
        private static let tokenizer = ["tokenizer.json": 11_423_705, "tokenizer_config.json": 5404,
                                        "special_tokens_map.json": 613, "added_tokens.json": 707]
    }

    /// Questions get an instruction in front; the notes they're compared with don't. This is how Qwen was trained.
    static let instruction = "Instruct: Given a question, find the personal notes that answer it\nQuery:"
    private static let maxTokens = 512
    private static let batchSize = 16

    public nonisolated let model: String
    public nonisolated let closeEnough: Float
    private let spec: Model
    private let directory: URL
    private let idleTime: Duration
    private var container: EmbedderModelContainer?
    private var loading: Task<EmbedderModelContainer?, Never>?
    private var download: Task<Bool, Never>?
    private var unloader: Task<Void, Never>?

    public init(_ spec: Model = .fourBit, in folder: URL = Paths.models, idleTime: Duration = .seconds(5 * 60)) {
        self.spec = spec
        model = "\(spec.name)@\(spec.revision.prefix(7))"
        closeEnough = spec.closeEnough
        directory = folder.appending(path: spec.name, directoryHint: .isDirectory)
        self.idleTime = idleTime
        Memory.cacheLimit = 32 * 1024 * 1024
    }

    public var isDownloaded: Bool {
        spec.files.allSatisfy { name, size in
            (try? directory.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize) == size
        }
    }

    public var isLoaded: Bool { container != nil }

    /// Downloads whatever's missing. True once the whole model is on the Mac. Safe to call any number of times.
    @discardableResult
    public func prepare() async -> Bool {
        if isDownloaded { return true }
        if let download { return await download.value }
        let task = Task { [spec, directory] in await Self.fetch(spec, into: directory) }
        download = task
        let done = await task.value
        download = nil
        return done
    }

    public func documents(_ texts: [String]) async -> [[Float]]? {
        await embed(texts)
    }

    public func query(_ text: String) async -> [Float]? {
        await embed([Self.instruction + text])?.first
    }

    /// Frees the model's memory now, rather than after the quiet minutes.
    public func unload() {
        unloader?.cancel()
        container = nil
        Memory.clearCache()
    }

    // MARK: Running

    private func embed(_ texts: [String]) async -> [[Float]]? {
        guard !texts.isEmpty else { return [] }
        guard let container = await loaded() else { return nil }
        defer { unloadLater() }
        var vectors: [[Float]] = []
        for start in stride(from: 0, to: texts.count, by: Self.batchSize) {
            let batch = Array(texts[start ..< min(start + Self.batchSize, texts.count)])
            vectors += await container.perform { context in Self.run(batch, context) }
        }
        return vectors
    }

    /// One padded batch through the model. The mask marks the real tokens, so the last real one is pooled.
    private static func run(_ texts: [String], _ context: EmbedderModelContext) -> [[Float]] {
        let end = context.tokenizer.eosTokenId ?? 0
        let tokens = texts.map { text in
            var ids = Array(context.tokenizer.encode(text: text, addSpecialTokens: true).prefix(maxTokens - 1))
            if ids.last != end { ids.append(end) }
            return ids
        }
        let length = tokens.map(\.count).max() ?? 1
        let ids = stacked(tokens.map { MLXArray($0 + Array(repeating: end, count: length - $0.count)) })
        let mask = stacked(tokens.map { MLXArray(Array(repeating: true, count: $0.count) + Array(repeating: false, count: length - $0.count)) })
        let output = context.model(ids, positionIds: nil, tokenTypeIds: nil, attentionMask: mask)
        let pooled = context.pooling(output, mask: mask, normalize: true)
        pooled.eval()
        return pooled.map { $0.asArray(Float.self) }
    }

    /// Never waits for a download: until the model's on the Mac, there's nothing to load.
    private func loaded() async -> EmbedderModelContainer? {
        if let container { return container }
        guard isDownloaded else { return nil }
        // Calls that arrive while it's loading share the one load.
        let load = loading ?? Task { [directory] in
            try? await EmbedderModelFactory.shared.loadContainer(from: directory, using: TokenizerLoader())
        }
        loading = load
        container = await load.value
        loading = nil
        return container
    }

    private func unloadLater() {
        unloader?.cancel()
        unloader = Task { [idleTime] in
            try? await Task.sleep(for: idleTime)
            guard !Task.isCancelled else { return }
            unload()
        }
    }

    // MARK: Downloading

    /// Each missing file goes to a temporary name first and only takes its real name once its size is right.
    private static func fetch(_ spec: Model, into directory: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, size) in spec.files.sorted(by: { $0.value < $1.value }) {
            let target = directory.appending(path: name)
            if (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size { continue }
            let url = URL(string: "https://huggingface.co/mlx-community/\(spec.name)/resolve/\(spec.revision)/\(name)")!
            guard let (temporary, response) = try? await URLSession.shared.download(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size else { return false }
            try? FileManager.default.removeItem(at: target)
            guard (try? FileManager.default.moveItem(at: temporary, to: target)) != nil else { return false }
        }
        return true
    }
}

/// Reads the model's tokenizer with swift-transformers.
private struct TokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        Bridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }

    private struct Bridge: MLXLMCommon.Tokenizer {
        let upstream: any Tokenizers.Tokenizer

        func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
        func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
        func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
        func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
        var bosToken: String? { upstream.bosToken }
        var eosToken: String? { upstream.eosToken }
        var unknownToken: String? { upstream.unknownToken }

        func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                               additionalContext: [String: any Sendable]?) throws -> [Int] {
            try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        }
    }
}

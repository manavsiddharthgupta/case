import CoreServices
import Foundation
import Safety

public struct FoundFile: Sendable, Equatable {
    public var url: URL
    public var kind: String
    /// When it last changed. Opening a file doesn't move this, so it stays the same between searches.
    public var date: Date?
    public var size: Int?
    public var isFolder: Bool
    public var matchedName: Bool
}

/// Finds the user's files with Spotlight, by name and by the text inside them, then keeps only what
/// `FilePolicy` allows. Names come back, never contents.
public enum FileSearch {
    public enum Kind: String, CaseIterable, Sendable {
        case pdf, document, spreadsheet, presentation, text, image, audio, video, archive, folder

        var contentType: String {
            switch self {
            case .pdf: "com.adobe.pdf"
            case .document: "public.composite-content"
            case .spreadsheet: "public.spreadsheet"
            case .presentation: "public.presentation"
            case .text: "public.text"
            case .image: "public.image"
            case .audio: "public.audio"
            case .video: "public.movie"
            case .archive: "public.archive"
            case .folder: "public.folder"
            }
        }
    }

    public struct Request: Sendable {
        public var words: [String]
        public var kind: Kind?
        public var withinDays: Int?
        public var folder: URL?

        public init(text: String, kind: Kind? = nil, withinDays: Int? = nil, folder: URL? = nil) {
            let all = text.split(whereSeparator: \.isWhitespace).map(String.init)
            let meaningful = all.filter { !Self.fillerWords.contains($0.lowercased()) }
            words = meaningful.isEmpty ? all : meaningful
            self.kind = kind
            self.withinDays = withinDays
            self.folder = folder
        }

        /// Every word must match, so "my resume" would miss a resume that never says "my".
        static let fillerWords: Set = [
            "my", "the", "a", "an", "of", "for", "and", "to", "in", "on", "with", "from", "file", "files", "document",
            "documents", "doc", "docs", "find", "show", "open", "latest", "recent", "new", "newest", "please",
        ]
    }

    public struct Result: Sendable {
        public var files: [FoundFile]
        /// Matches left out because they're secret, so Claude can say so instead of searching again.
        public var hiddenAsPrivate: Int
    }

    /// Spotlight's matches include every dependency and cache, and come in no order. So there are two
    /// searches: names only, which stays quick with thousands of matches, so a file named after the words
    /// is never cut; and names or text, capped, for files that only mention them.
    private static let nameLimit = 10_000
    private static let textLimit = 2_000

    public static func run(_ request: Request, limit: Int = 10, policy: FilePolicy = .standard) async -> Result {
        let scopes = request.folder.map { [$0] } ?? searchScopes(policy)
        async let named = request.words.isEmpty ? [] : spotlight(query(for: request, namesOnly: true), in: scopes, limit: nameLimit)
        async let mentioned = spotlight(query(for: request), in: scopes, limit: textLimit)
        var seen = Set<URL>()
        let hits = (await named + mentioned).filter { seen.insert($0.url).inserted }

        var allowed: [Hit] = [], hiddenAsPrivate = 0
        for hit in hits {
            switch policy.check(hit.url) {
            case .allowed: allowed.append(hit)
            case .secret: hiddenAsPrivate += 1
            case .outOfReach, .noise: continue
            }
        }
        let files = rank(allowed, words: request.words).prefix(limit).map { describe($0, words: request.words) }
        return Result(files: files, hiddenAsPrivate: hiddenAsPrivate)
    }

    // MARK: Query

    /// Every word must match the name, or else a word in the text. Words are quoted, so they can't change the query.
    static func query(for request: Request, namesOnly: Bool = false) -> String {
        var terms = request.words.map { word in
            let word = escaped(word)
            let name = "kMDItemFSName == \"*\(word)*\"cd"
            return namesOnly ? name : "(\(name) || kMDItemTextContent == \"\(word)*\"cdw)"
        }
        if let kind = request.kind { terms.append("kMDItemContentTypeTree == \"\(kind.contentType)\"") }
        if let days = request.withinDays { terms.append("kMDItemFSContentChangeDate >= $time.today(-\(max(days, 0)))") }
        return terms.isEmpty ? "kMDItemFSName == \"*\"" : terms.joined(separator: " && ")
    }

    static func escaped(_ word: String) -> String {
        word.reduce(into: "") { result, character in
            if "\\\"*".contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    private static func searchScopes(_ policy: FilePolicy) -> [URL] {
        let drives = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return [policy.home] + drives.filter { $0.path.hasPrefix("/Volumes/") }
    }

    // MARK: Spotlight

    struct Hit {
        var url: URL
        var changed: Date?
        var opened: Date?

        /// For ranking: what the user touched last comes first.
        var recency: Date { opened ?? changed ?? .distantPast }
    }

    /// Spotlight's synchronous search blocks its thread, so it runs here instead of on Swift's few shared
    /// threads, where several at once could take them all and stall.
    private static let spotlightQueue = DispatchQueue(label: "case.spotlight", attributes: .concurrent)

    private static func spotlight(_ query: String, in scopes: [URL], limit: Int) async -> [Hit] {
        await withCheckedContinuation { continuation in
            spotlightQueue.async { continuation.resume(returning: searchNow(query, in: scopes, limit: limit)) }
        }
    }

    private static func searchNow(_ query: String, in scopes: [URL], limit: Int) -> [Hit] {
        guard let search = MDQueryCreate(kCFAllocatorDefault, query as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(search, scopes.map(\.path) as CFArray, 0)
        MDQuerySetMaxCount(search, limit)
        guard MDQueryExecute(search, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }

        return (0..<MDQueryGetResultCount(search)).compactMap { index in
            guard let pointer = MDQueryGetResultAtIndex(search, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { return nil }
            return Hit(
                url: URL(filePath: path),
                changed: MDItemCopyAttribute(item, kMDItemContentModificationDate) as? Date,
                opened: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            )
        }
    }

    // MARK: Ranking

    /// Documents before code, then files whose name has more of the words, then the most recently used.
    static func rank(_ hits: [Hit], words: [String]) -> [Hit] {
        let scored = hits.map { (hit: $0, names: nameMatches(in: $0.url, words: words), isCode: isCode($0.url)) }
        return scored.sorted { a, b in
            if a.isCode != b.isCode { return !a.isCode }
            if a.names != b.names { return a.names > b.names }
            return a.hit.recency > b.hit.recency
        }.map(\.hit)
    }

    /// Code and data files name and mention everything ("invoice" is in every billing test, "resume" in
    /// parser fixtures), so they come after the user's documents.
    private static let codeExtensions: Set = [
        "swift", "ts", "tsx", "mts", "js", "jsx", "mjs", "cjs", "py", "rb", "go", "rs", "java", "kt", "c", "h", "cpp", "hpp",
        "m", "mm", "cs", "php", "sh", "zsh", "css", "scss", "vue", "svelte", "sql", "json", "yml", "yaml", "toml", "xml", "plist",
    ]

    private static func isCode(_ url: URL) -> Bool {
        codeExtensions.contains(url.pathExtension.lowercased())
    }

    private static func nameMatches(in url: URL, words: [String]) -> Int {
        words.filter { url.lastPathComponent.localizedCaseInsensitiveContains($0) }.count
    }

    /// macOS calls .ts files "MPEG-2 Transport Stream" (a video format), which would mislead Claude.
    private static let kindNames = ["ts": "TypeScript source", "tsx": "TypeScript JSX source", "mts": "TypeScript source"]

    private static func describe(_ hit: Hit, words: [String]) -> FoundFile {
        let values = try? hit.url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .isDirectoryKey, .isPackageKey])
        let isFolder = values?.isDirectory == true && values?.isPackage != true
        return FoundFile(
            url: hit.url,
            kind: kindNames[hit.url.pathExtension.lowercased()] ?? values?.localizedTypeDescription ?? "File",
            date: hit.changed,
            size: isFolder ? nil : values?.fileSize,
            isFolder: isFolder,
            matchedName: words.isEmpty || nameMatches(in: hit.url, words: words) == words.count
        )
    }
}

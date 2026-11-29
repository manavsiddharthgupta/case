import Brain
import CaseCore
import Foundation
import Hands
import Safety

/// Finding, opening and reading the user's files. Search returns names only; Claude gets a file's text
/// only by asking for that one file, and only for files a search turned up.
enum FileTools {
    static func all(confirm: @escaping Confirm) -> [Tool] {
        [find, open(confirm: confirm), read]
    }

    private static let policy = FilePolicy.standard
    private static let found = FoundFiles()
    /// A part of a long file: about 8k tokens, so each reply still comes quickly.
    private static let longestText = 30_000

    private static let find = Tool(
        name: "find_files",
        description: "Searches the user's files by name and by the text inside them (Spotlight), best match first. "
            + "Returns up to 10 paths with kind, date and size, never contents. Private files like keys and "
            + "password exports are never returned. Every word must match, so use one or two distinctive words. "
            + "If a result fits, stop and answer. If none does, try once more with other words "
            + "(a synonym, a person's name, or a kind), then answer either way. "
            + "Use read_file when the answer needs what's inside a file.",
        schema: Toolbox.schema([
            "words": ["type": "string", "description": "Words in the file's name or text, like \"rent agreement\". Empty lists the newest files."],
            "kind": ["type": "string", "enum": .array(FileSearch.Kind.allCases.map { .string($0.rawValue) })],
            "within_days": ["type": "integer", "description": "Only files changed in the last this many days."],
            "folder": ["type": "string", "description": "Only look inside this folder, like ~/Downloads or a path from an earlier result."],
        ], optional: ["kind", "within_days", "folder"])
    ) { input in
        var request = FileSearch.Request(
            text: input["words"]?.string ?? "",
            kind: input["kind"]?.string.flatMap(FileSearch.Kind.init),
            withinDays: input["within_days"]?.int
        )
        if let folder = input["folder"]?.string {
            let url = policy.resolve(folder)
            guard policy.check(url) == .allowed else { return .error("Case can't look inside \(folder).") }
            request.folder = url
        }
        guard !request.words.isEmpty || request.kind != nil || request.withinDays != nil || request.folder != nil else {
            return .error("Give some words, a kind, a number of days or a folder to search.")
        }

        let result = await FileSearch.run(request)
        await found.add(result.files.map(\.url))
        return Tool.Result(summary(of: result))
    }

    private static func open(confirm: @escaping Confirm) -> Tool {
        Tool(
            name: "open_file",
            description: "Opens a file in its app, or a folder in Finder, using a path from find_files. "
                + "Files that run or install things are refused. A file downloaded in the last day asks the user first.",
            schema: Toolbox.schema(["path": ["type": "string"]])
        ) { input in
            let url: URL
            switch await lookup(input) {
            case .file(let file): url = file
            case .refused(let reason): return .error(reason)
            }
            if case .refuse(let reason) = Files.openVerdict(for: url) { return .error(reason) }

            let name = url.lastPathComponent
            if let download = Files.recentDownload(url) {
                let when = "Downloaded " + download.date.formatted(.relative(presentation: .named))
                let confirmation = Confirmation(title: "Open \(name)?", detail: [when, download.site].compactMap(\.self).joined(separator: " from "), action: "Open")
                guard await confirm(confirmation) else { return .error("The user said no, so \(name) wasn't opened.") }
            }
            do {
                try await Files.open(url)
                return Tool.Result("Opened \(name).")
            } catch {
                return .error("Couldn't open \(name): \(error.localizedDescription)")
            }
        }
    }

    private static let read = Tool(
        name: "read_file",
        description: "Reads the text of one file from find_files: PDF, Word, RTF, plain text, Markdown, CSV or code. "
            + "PDFs are read up to page \(mostPages). Bank account, card and social security numbers are hidden as •••. "
            + "A long file comes in parts; ask for the next part only if the answer needs it.",
        schema: Toolbox.schema(["path": ["type": "string"], "part": part], optional: ["part"])
    ) { input in
        switch await lookup(input) {
        case .file(let url): await readText(url, part: input["part"]?.int ?? 1)
        case .refused(let reason): .error(reason)
        }
    }

    // MARK: Reading

    /// Most pages read from one PDF.
    static let mostPages = 20
    static let part: JSON = ["type": "integer", "description": "Which part of a long file, from 1."]

    /// A file's text for Claude, one part at a time. Files with a private key in them are refused.
    static func readText(_ url: URL, part: Int) async -> Tool.Result {
        let text: String
        do {
            text = try await Files.text(of: url, pages: mostPages)
        } catch {
            return .error(describe(error))
        }
        if FilePolicy.containsSecret(text) { return .error("\(url.lastPathComponent) has a private key or secret in it, so Case won't read it.") }
        return Tool.Result(shared(text, from: policy.shortPath(url), part: part))
    }

    /// A file's text as Claude gets it: passwords, bank account, card and social security numbers hidden, and a long
    /// file split into parts at line ends, so no row is cut in two. Nothing else is held back, so reading never asks.
    static func shared(_ text: String, from path: String, part: Int = 1) -> String {
        let (withoutSecrets, hidden) = Redaction.hidingSecrets(in: text)
        let safeText = IDNumbers.hiding(in: withoutSecrets)
        let parts = parts(of: safeText)
        let number = min(max(part, 1), parts.count)
        var notes: [String] = []
        if hidden > 0 { notes.append("Case hid \(hidden) password or key value(s) in this file.") }
        if safeText.contains(IDNumbers.mark) { notes.append("Numbers shown as \(IDNumbers.mark) were hidden on purpose. Never guess or repeat them.") }
        let heading = parts.count == 1 ? "Text of \(path):" : "Text of \(path), part \(number) of \(parts.count):"
        var reply = (notes + [heading + "\n\n" + parts[number - 1]]).joined(separator: "\n")
        if number < parts.count { reply += "\n\n[End of part \(number) of \(parts.count). Ask for part \(number + 1) for more.]" }
        return reply
    }

    private static func parts(of text: String) -> [Substring] {
        var parts: [Substring] = []
        var rest = text[...]
        while rest.count > longestText {
            let limit = rest.index(rest.startIndex, offsetBy: longestText)
            let end = rest[..<limit].lastIndex(of: "\n").map { rest.index(after: $0) } ?? limit
            parts.append(rest[..<end])
            rest = rest[end...]
        }
        return parts + [rest]
    }

    /// A noted file where it was, or, if it's been moved, the file with its name that Spotlight finds. Nil when it's
    /// gone, or somewhere Case doesn't read.
    static func locate(_ path: String) async -> URL? {
        let url = policy.resolve(path)
        let name = url.lastPathComponent
        let place = FileManager.default.fileExists(atPath: url.path)
            ? url
            : await FileSearch.run(FileSearch.Request(text: name)).files.first { $0.url.lastPathComponent == name }?.url
        return place.flatMap { policy.check($0) == .allowed ? $0 : nil }
    }

    // MARK: Helpers

    private enum Lookup {
        case file(URL)
        case refused(String)
    }

    /// The file Claude means, if Case may touch it.
    private static func lookup(_ input: JSON) async -> Lookup {
        let path = input["path"]?.string ?? ""
        let url = policy.resolve(path)
        switch policy.check(url) {
        case .allowed: break
        case .secret: return .refused("That looks like a private file (keys, passwords or secrets). Case never opens or reads those.")
        case .outOfReach(let reason): return .refused(reason)
        case .noise: return .refused("That's build output or app data, not one of the user's files.")
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return .refused("There's nothing at \(path).") }
        guard await found.contains(url) else {
            return .refused("Find it with find_files first. Case only opens and reads files a search turned up.")
        }
        return .file(url)
    }

    /// macOS asks the user before Case reads Desktop, Documents, Downloads or a drive; a "no" lands here.
    private static func describe(_ error: any Error) -> String {
        let error = error as NSError
        guard error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError else { return error.localizedDescription }
        return "Case doesn't have access to that folder. The user can allow it in System Settings → Privacy & Security → Files & Folders."
    }

    private static func summary(of result: FileSearch.Result) -> String {
        var lines = result.files.isEmpty ? ["No files matched."] : ["Best match first:"]
        for file in result.files {
            var facts = [file.kind]
            if let date = file.date { facts.append(date.formatted(date: .abbreviated, time: .omitted)) }
            if let size = file.size { facts.append(Int64(size).formatted(.byteCount(style: .file))) }
            if !file.matchedName { facts.append("matched text inside") }
            lines.append("- `\(policy.shortPath(file.url))` (\(facts.joined(separator: ", ")))")
        }
        if result.hiddenAsPrivate > 0 {
            lines.append("\(result.hiddenAsPrivate) more matched but look private (keys, passwords or secrets), so they're left out. "
                + "The user can open those themselves.")
        }
        return lines.joined(separator: "\n")
    }
}

/// Files a search turned up while Case is running. Open and read accept only these, so a path planted
/// in a web page or email can't point Case at a file the user never looked for.
private actor FoundFiles {
    private var paths: Set<String> = []

    func add(_ urls: [URL]) {
        paths.formUnion(urls.map(Self.key))
    }

    func contains(_ url: URL) -> Bool {
        paths.contains(Self.key(url))
    }

    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
    }
}

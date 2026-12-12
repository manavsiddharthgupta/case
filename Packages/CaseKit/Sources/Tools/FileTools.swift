import Brain
import CaseCore
import Foundation
import Hands
import Safety

enum FileTools {
    static var all: [Tool] {
        [find, open(), read]
    }

    static let policy = FilePolicy.standard
    private static let found = FoundFiles()
    private static let longestText = 30_000

    private static let find = Tool(
        name: "files_find",
        description: "Searches the user's files by name and by the words inside them (Spotlight), best match first, and "
            + "returns up to 10 paths with kind, date and size, never contents. Every word must match, so give one or "
            + "two distinctive words, like \"lease\" or \"Goa itinerary\". If one fits, stop and answer; if none does, "
            + "try once more with other words, then answer either way. Private files like keys and password exports are "
            + "never returned. To read what's inside, use files_read with a path it gave.",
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

    private static func open() -> Tool {
        Tool(
            name: "files_open",
            description: "Opens a file in its app, or a folder in Finder, by a path from files_find. Files that run or install "
                + "things are refused.",
            schema: Toolbox.schema(["path": ["type": "string"]])
        ) { input in
            let url: URL
            switch await lookup(input) {
            case .file(let file): url = file
            case .refused(let reason): return .error(reason)
            }
            if case .refuse(let reason) = Files.openVerdict(for: url) { return .error(reason) }

            let name = url.lastPathComponent
            do {
                try await Files.open(url)
                return Tool.Result("Opened \(name).")
            } catch {
                return .error("Couldn't open \(name): \(error.localizedDescription)")
            }
        }
    }

    private static let read = Tool(
        name: "files_read",
        description: "Reads the text of one file by a path from files_find: PDF, Word, RTF, plain text, Markdown, CSV or code. "
            + "PDFs are read up to page 20, and bank account, card and ID numbers come back as •••. A long file comes "
            + "in parts; ask for the next part only if the answer needs it. Not for a window the user has open: use "
            + "screen_read.",
        schema: Toolbox.schema(["path": ["type": "string"], "part": part], optional: ["part"])
    ) { input in
        switch await lookup(input) {
        case .file(let url): await readText(url, part: input["part"]?.int ?? 1)
        case .refused(let reason): .error(reason)
        }
    }

    // MARK: Reading

    static let mostPages = 20
    static let part: JSON = ["type": "integer", "description": "Which part of a long file, from 1."]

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

    // MARK: Helpers

    private enum Lookup {
        case file(URL)
        case refused(String)
    }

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
            return .refused("Find it with files_find first. Case only opens and reads files a search turned up.")
        }
        return .file(url)
    }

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

import CaseCore
import Foundation
import Safety

public struct LineFile: Sendable {
    let url: URL?
    let longest: Int

    public init(url: URL?, longest: Int) {
        self.url = url
        self.longest = longest
    }

    public var text: String? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public var lines: [String] { Self.lines(in: text) }

    public static func lines(in text: String?) -> [String] {
        (text ?? "").split(whereSeparator: \.isNewline).map { line in
            line.trimmingCharacters(in: .whitespaces).replacing(/^([-*•]|\d+[.)])\s+/, with: "").trimmingCharacters(in: .whitespaces)
        }
        .filter { !$0.isEmpty }
    }

    public func save(lines: [String]) {
        save(Self.text(of: lines))
    }

    public func fits(_ lines: [String]) -> Bool {
        Self.text(of: lines).count <= longest
    }

    static func text(of lines: [String]) -> String {
        lines.map { $0.replacing(/\s*\n\s*/, with: " ").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { "- " + $0 }.joined(separator: "\n")
    }

    public func save(_ text: String) {
        guard let url else { return }
        var kept = Redaction.hidingSecrets(in: text).text.trimmingCharacters(in: .whitespacesAndNewlines)
        if kept.count > longest {
            let cut = kept.prefix(longest)
            kept = String(cut.lastIndex(of: "\n").map { cut[..<$0] } ?? cut)
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(kept.utf8).write(to: url, options: .atomic)
    }
}

public struct AboutYou: Sendable {
    public static let longest = 2000
    private let file: LineFile

    public init(url: URL? = Paths.aboutYou) {
        file = LineFile(url: url, longest: Self.longest)
    }

    public var text: String? { file.text }
    public var lines: [String] { file.lines }
    public static func lines(in text: String?) -> [String] { LineFile.lines(in: text) }
    public func save(lines: [String]) { file.save(lines: lines) }
    public func save(_ text: String) { file.save(text) }
    public func fits(_ lines: [String]) -> Bool { file.fits(lines) }

    static func moveOldFile(from old: URL, to new: URL) {
        let files = FileManager.default
        guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return }
        try? files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.moveItem(at: old, to: new)
    }
}

public enum KnownApp: String, CaseIterable, Codable, Sendable, Identifiable {
    case messages, contacts, reminders, chrome

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .messages: "Messages"
        case .contacts: "Contacts"
        case .reminders: "Reminders"
        case .chrome: "Chrome"
        }
    }

    public var hint: String {
        switch self {
        case .messages: "Tell Case how you text, like “with Mom, always Hindi”"
        case .contacts: "Tell Case about your contacts, like “Mom is saved as Mummy”"
        case .reminders: "Tell Case how you like reminders, like “evening means 7 PM”"
        case .chrome: "Tell Case how you use Chrome, like “Work profile for GitHub”"
        }
    }
}

public struct AppNotes: Sendable {
    public static let longest = 800
    public let app: KnownApp
    private let file: LineFile

    public init(_ app: KnownApp, folder: URL? = Paths.appNotes) {
        self.app = app
        file = LineFile(url: folder?.appending(path: "\(app.rawValue).md"), longest: Self.longest)
    }

    public var lines: [String] { file.lines }
    public func save(lines: [String]) { file.save(lines: lines) }
    public func fits(_ lines: [String]) -> Bool { file.fits(lines) }
}

import Foundation

public struct Entry: Sendable, Equatable, Identifiable {
    public var id: String
    public var at: Date
    public var text: String
    public var source: NoteSource
    public var link: URL?
    public var project: String?
    public var reminder: String?
    public var isLearned: Bool

    public init(id: String, at: Date, text: String, source: NoteSource = .chat, link: URL? = nil, project: String? = nil,
                reminder: String? = nil, isLearned: Bool = false) {
        self.id = id
        self.at = at
        self.text = text
        self.source = source
        self.link = link
        self.project = project
        self.reminder = reminder
        self.isLearned = isLearned
    }
}

public enum NoteSource: Sendable, Equatable {
    case chat
    case website
    case file(String)

    var stored: String {
        switch self {
        case .chat: "chat"
        case .website: "website"
        case .file(let name): "file: " + name
        }
    }

    // Notes written before sources were simplified stored whichever app was in front, or "Downloads — name".
    static func reading(_ stored: String?, link: URL?, path: String?) -> NoteSource {
        let stored = stored?.trimmingCharacters(in: .whitespaces) ?? ""
        if stored == "chat" { return .chat }
        if stored == "website" { return .website }
        if stored.hasPrefix("file:") { return .file(stored.dropFirst(5).trimmingCharacters(in: .whitespaces)) }
        if stored.hasPrefix("Downloads") || path != nil {
            let name = path.map { ($0 as NSString).lastPathComponent }
                ?? stored.split(separator: "—", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return .file(name)
        }
        return link == nil ? .chat : .website
    }
}

extension Sequence<Entry> {
    public var reminderIDs: [String: String] {
        Dictionary(compactMap { entry in entry.reminder.map { (entry.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}

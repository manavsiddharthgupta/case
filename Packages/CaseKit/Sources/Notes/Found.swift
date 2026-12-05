public enum Found: Sendable, Equatable {
    case note(Entry)
    case summary(Day, String)

    public var id: String {
        switch self {
        case .note(let entry): entry.id
        case .summary(let day, _): "summary-\(day)"
        }
    }

    public var entry: Entry? {
        if case .note(let entry) = self { entry } else { nil }
    }

    public var text: String {
        switch self {
        case .note(let entry): entry.text
        case .summary(_, let text): text
        }
    }
}

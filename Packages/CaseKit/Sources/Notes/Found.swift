/// One search result: a note, or a day's summary found by its meaning.
public enum Found: Sendable, Equatable {
    case note(Entry)
    case summary(Day, String)

    public var id: String {
        switch self {
        case .note(let entry): entry.id
        case .summary(let day, _): "summary-\(day)"
        }
    }

    public var text: String {
        switch self {
        case .note(let entry): entry.text
        case .summary(_, let text): text
        }
    }
}

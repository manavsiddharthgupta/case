import Foundation

public struct Entry: Sendable, Equatable, Identifiable {
    public var id: String
    public var at: Date
    public var text: String
    public var record: Record?
    /// The app and window it was noted from, like "Chrome — IndiGo booking".
    public var source: String?
    /// The file the note is about, which Case opens when a question needs more than the note says.
    public var file: NoteFile?
    /// The web page it was noted from, to open again.
    public var link: URL?

    public init(id: String, at: Date, text: String, record: Record? = nil, source: String? = nil, file: NoteFile? = nil,
                link: URL? = nil) {
        self.id = id
        self.at = at
        self.text = text
        self.record = record
        self.source = source
        self.file = file
        self.link = link
    }
}

/// Where a noted file is, and the days it's about: a statement covers its period. Case keeps no copy of the
/// file; the note says what it is, and the file itself is read again when a question needs its details.
public struct NoteFile: Sendable, Equatable {
    /// Like "~/Downloads/gpay_statement.pdf".
    public var path: String
    public var covers: ClosedRange<Day>?

    public init(path: String, covers: ClosedRange<Day>? = nil) {
        self.path = path
        self.covers = covers
    }

    /// From the plain dates it's stored as. Nil unless both are real days in order.
    public static func covering(from: String?, to: String?) -> ClosedRange<Day>? {
        guard let from = from.flatMap(Day.init), let to = to.flatMap(Day.init), from <= to else { return nil }
        return from ... to
    }
}

/// The numbers and date behind a note, so totals are worked out in Swift, never guessed.
public struct Record: Sendable, Equatable {
    /// "purchase", "payment", "bill", "task", "booking" or "event". Kinds group what Case does with a note
    /// (add it up, list what's due, list what's on), not its topic.
    public var kind: String
    /// When it happens or is due: the flight's day, not the booking's.
    public var happens: Day?
    public var amount: Decimal?
    public var currency: String?
    public var merchant: String?
    public var category: String?

    public init(kind: String, happens: Day? = nil, amount: Decimal? = nil, currency: String? = nil, merchant: String? = nil, category: String? = nil) {
        self.kind = kind
        self.happens = happens
        self.amount = amount
        self.currency = currency
        self.merchant = merchant
        self.category = category
    }

    /// From the plain strings it's stored as, in note files and the index. Nil when there's no kind.
    init?(storedKind kind: String?, happens: String?, amount: String?, currency: String?, merchant: String?, category: String?) {
        guard let kind else { return nil }
        self.init(kind: kind, happens: happens.flatMap(Day.init), amount: amount.flatMap { Decimal(string: $0) },
                  currency: currency, merchant: merchant, category: category)
    }

    var storedAmount: String? { amount.map { "\($0)" } }
}

public struct RecordFilter: Sendable {
    public var kind: String?
    public var from: Day?
    public var to: Day?
    /// Match dates by when it happens (a flight's day) rather than when it was noted.
    public var byHappening: Bool
    public var merchant: String?
    public var category: String?

    public init(kind: String? = nil, from: Day? = nil, to: Day? = nil, byHappening: Bool = false, merchant: String? = nil, category: String? = nil) {
        self.kind = kind
        self.from = from
        self.to = to
        self.byHappening = byHappening
        self.merchant = merchant
        self.category = category
    }
}

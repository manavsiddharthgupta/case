import Foundation

public struct Entry: Sendable, Equatable, Identifiable {
    public var id: String
    public var at: Date
    public var text: String
    public var record: Record?
    public var source: String?
    public var file: NoteFile?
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

public struct NoteFile: Sendable, Equatable {
    public var path: String
    public var covers: ClosedRange<Day>?

    public init(path: String, covers: ClosedRange<Day>? = nil) {
        self.path = path
        self.covers = covers
    }

    public static func covering(from: String?, to: String?) -> ClosedRange<Day>? {
        guard let from = from.flatMap(Day.init), let to = to.flatMap(Day.init), from <= to else { return nil }
        return from ... to
    }
}

public struct Record: Sendable, Equatable {
    public var kind: String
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

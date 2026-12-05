import CaseCore
import Foundation

struct Counted: Equatable {
    enum Direction: String, CaseIterable {
        case paid, received
    }

    var what: String
    var amount: Decimal
    var currency: String
    var direction: Direction

    init(what: String, amount: Decimal, currency: String, direction: Direction) {
        self.what = what
        self.amount = amount
        self.currency = currency
        self.direction = direction
    }

    init?(_ json: JSON) {
        guard let what = json["what"]?.string, let amount = json["amount"]?.amount, let direction = json["direction"]?.string.flatMap(Direction.init) else { return nil }
        self.init(what: what, amount: amount, currency: json["currency"]?.string?.uppercased() ?? "", direction: direction)
    }

    static func summary(of items: [Counted]) -> String {
        let totals = Direction.allCases.compactMap { direction -> String? in
            let these = items.filter { $0.direction == direction }
            guard !these.isEmpty else { return nil }
            let sums = Dictionary(grouping: these, by: \.currency).mapValues { $0.reduce(Decimal(0)) { $0 + $1.amount } }
            let money = sums.sorted { $0.key < $1.key }.map { NoteTools.money($0.value, $0.key) ?? "" }.joined(separator: " + ")
            return "\(direction.rawValue.capitalized): \(money) (\(these.count))"
        }
        let list = items.map { "- \($0.what) · \($0.direction.rawValue) \(NoteTools.money($0.amount, $0.currency) ?? "")" }
        return totals.joined(separator: "\n") + "\n\nCounted:\n" + list.joined(separator: "\n")
    }
}

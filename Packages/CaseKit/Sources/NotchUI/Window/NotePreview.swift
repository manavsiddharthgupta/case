import Foundation

/// What a day's card on the Notes page shows without opening it: its newest few notes, what they add up to, and
/// where they came from. And how the cards are grouped: this week, then each month.
enum NotePreview {
    /// How many notes a card shows before "+N more".
    static let shown = 3

    /// The newest notes, already sorted newest first.
    static func lead(_ day: NoteDay) -> [NoteRow] { Array(day.notes.prefix(shown)) }

    static func more(_ day: NoteDay) -> Int { max(0, day.notes.count - shown) }

    /// A kind of record in a day, counted: "2 bills" with what they add up to, "1 ticket".
    struct Kind: Equatable {
        var count: Int
        var word: String
        var total: String?

        var counted: String { "\(count) \(count == 1 ? word : NotePreview.plural(word))" }
    }

    /// The day's records by kind, in the order first seen. Amounts are added up when they're all in one currency.
    static func kinds(_ day: NoteDay) -> [Kind] {
        var order: [String] = []
        var found: [String: [String?]] = [:]
        for note in day.notes {
            guard let tag = note.tag?.trimmingCharacters(in: .whitespaces), !tag.isEmpty else { continue }
            let word = tag.lowercased()
            if found[word] == nil { order.append(word) }
            found[word, default: []].append(note.amount)
        }
        return order.map { word in
            let amounts = found[word] ?? []
            return Kind(count: amounts.count, word: word, total: total(amounts.compactMap(\.self)))
        }
    }

    /// "₹649" and "₹318" make "₹967". Nothing when there's none, or they can't be added.
    static func total(_ amounts: [String]) -> String? {
        guard let first = amounts.first else { return nil }
        guard amounts.count > 1 else { return first }
        var symbol: String?
        var sum = 0.0
        for amount in amounts {
            let sign = String(amount.prefix { !$0.isNumber })
            let number = amount.dropFirst(sign.count).replacingOccurrences(of: ",", with: "")
            guard let value = Double(number), symbol == nil || symbol == sign else { return nil }
            symbol = sign
            sum += value
        }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0 ... 2))
            .locale(Locale(identifier: symbol == "₹" ? "en_IN" : "en_US"))
        return (symbol ?? "") + sum.formatted(format)
    }

    static func plural(_ word: String) -> String {
        if word.hasSuffix("s") || word.hasSuffix("x") || word.hasSuffix("ch") { return word + "es" }
        if word.hasSuffix("y"), let before = word.dropLast().last, !"aeiou".contains(before) { return word.dropLast() + "ies" }
        return word + "s"
    }

    /// Where the day's notes came from, each once, in the order first seen.
    static func sources(_ day: NoteDay) -> [String] {
        var seen = Set<String>()
        return day.notes.compactMap(\.from).filter { seen.insert($0).inserted }
    }

    /// "This week" for the last seven days, then a heading for each month: "November", or "November 2025" for an
    /// earlier year. Days keep their order. A day without a start goes with the one before it.
    static func groups(_ days: [NoteDay], now: Date, calendar: Calendar) -> [(title: String, days: [NoteDay])] {
        var groups: [(title: String, days: [NoteDay])] = []
        let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
        for day in days {
            let title: String
            if let start = day.start {
                if start >= weekAgo {
                    title = "This week"
                } else {
                    var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.wide)
                    if calendar.component(.year, from: start) != calendar.component(.year, from: now) { style = style.year() }
                    title = start.formatted(style)
                }
            } else {
                title = groups.last?.title ?? "Earlier"
            }
            if groups.last?.title == title {
                groups[groups.count - 1].days.append(day)
            } else {
                groups.append((title, [day]))
            }
        }
        return groups
    }
}

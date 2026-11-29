import ApplicationServices
import Foundation

/// The day, month and year boxes inside a date field, in the order the field shows them. A date can't be set
/// in one go; it's typed box by box, starting from the first, so the order decides which digits go where.
struct DateParts {
    enum Part: String, CaseIterable {
        case day, month, year

        /// How many digits a person types into it.
        var width: Int { self == .year ? 4 : 2 }
    }

    /// The boxes, in the order they show.
    let boxes: [(part: Part, element: AXUIElement, value: String)]

    init(in field: AXUIElement) {
        var found: [(label: String, element: AXUIElement, value: String)] = []
        var stack = [field]
        while let element = stack.popLast(), found.count < 3 {
            if Accessibility.value(element, kAXRoleAttribute) == kAXIncrementorRole as String {
                let label: String = Accessibility.value(element, kAXDescriptionAttribute) ?? Accessibility.value(element, kAXTitleAttribute) ?? ""
                let value = Accessibility.value(element, kAXValueAttribute).map { "\($0 as AnyObject)" } ?? ""
                found.append((label, element, value))
            }
            stack += Accessibility.children(element).reversed()
        }
        let order = Self.order(labels: found.map(\.label))
        boxes = zip(order, found).map { ($0, $1.element, $1.value) }
    }

    /// "1995-04-12" once every box is set, so the order never needs guessing. Empty when none is; a half-set
    /// date shows its boxes, like "12/–/– (day/month/year)".
    var shown: String {
        let numbers = Dictionary(boxes.compactMap { box in Int(box.value).flatMap { $0 > 0 ? (box.part, $0) : nil } }) { first, _ in first }
        if numbers.isEmpty { return "" }
        if let year = numbers[.year], let month = numbers[.month], let day = numbers[.day] {
            return Self.written(year: year, month: month, day: day)
        }
        return boxes.map { numbers[$0.part].map(String.init) ?? "–" }.joined(separator: "/")
            + " (" + boxes.map(\.part.rawValue).joined(separator: "/") + ")"
    }

    static func written(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Which box is which. Chrome labels them "Day …", "Month …", "Year …"; in other languages the Mac's own
    /// date order is used.
    static func order(labels: [String], locale: Locale = .current) -> [Part] {
        let named = labels.compactMap { label in
            Part.allCases.first { label.lowercased().hasPrefix($0.rawValue) }
        }
        if named.count == labels.count, Set(named).count == named.count { return named }
        return localOrder(locale)
    }

    /// The order the Mac writes dates in: day first in India and the UK, month first in the US.
    static func localOrder(_ locale: Locale) -> [Part] {
        let format = DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: locale) ?? "dd/MM/yyyy"
        let place: [Part: String.Index] = [
            .day: format.firstIndex(of: "d"), .month: format.firstIndex(of: "M"), .year: format.firstIndex(of: "y"),
        ].compactMapValues(\.self)
        return place.count == 3 ? Part.allCases.sorted { place[$0]! < place[$1]! } : [.day, .month, .year]
    }

    /// The digits to type for a date, box by box: "12041995" for 12 April 1995 in day-month-year order.
    static func digits(year: Int, month: Int, day: Int, order: [Part]) -> String {
        order.map { part in
            let number = switch part {
            case .day: day
            case .month: month
            case .year: year
            }
            return String(format: "%0\(part.width)d", number)
        }.joined()
    }
}

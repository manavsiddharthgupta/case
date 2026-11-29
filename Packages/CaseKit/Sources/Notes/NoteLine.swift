import Foundation

/// How entries are written in a note file. The hidden comment keeps everything the index needs, so it can
/// always be rebuilt from the files.
///
///     - 14:05 · Bought IndiGo BLR → DEL, 12 Dec · ₹6,240 <!-- case {"amount":"6240","id":"a1b2c3d4",…} -->
enum NoteLine {
    private struct Details: Codable {
        var id: String
        var kind, happens, amount, currency, merchant, category, source: String?
        var path, from, to: String?
        var link: String?
    }

    private static var pattern: Regex<(Substring, Substring, Substring, Substring, Substring?)> {
        /^- (\d{2}):(\d{2}) · (.*?)(?: <!-- case (\{.*\}) -->)?$/
    }

    static func text(of entry: Entry, in calendar: Calendar) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: entry.at)
        let record = entry.record
        let details = Details(
            id: entry.id, kind: record?.kind, happens: record?.happens?.description, amount: record?.storedAmount,
            currency: record?.currency, merchant: record?.merchant, category: record?.category, source: entry.source,
            path: entry.file?.path, from: entry.file?.covers?.lowerBound.description, to: entry.file?.covers?.upperBound.description,
            link: entry.link?.absoluteString
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(details)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "- " + String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0) + " · \(entry.text) <!-- case \(json) -->"
    }

    /// Every entry in a day's file. A line typed by hand without Case's shape is still a note, at the start of the day.
    static func entries(in file: String, day: Day, name: String, calendar: Calendar) -> [Entry] {
        file.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { number, line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            guard let match = line.wholeMatch(of: pattern), let hour = Int(match.1), let minute = Int(match.2) else {
                let text = line.hasPrefix("- ") ? String(line.dropFirst(2)) : line
                return Entry(id: "\(name)-\(number + 1)", at: day.start(in: calendar), text: text)
            }
            let details = match.4.flatMap { try? JSONDecoder().decode(Details.self, from: Data($0.utf8)) }
            return Entry(
                id: details?.id ?? "\(name)-\(number + 1)",
                at: day.at(hour: hour, minute: minute, in: calendar),
                text: String(match.3),
                record: details.flatMap { Record(storedKind: $0.kind, happens: $0.happens, amount: $0.amount, currency: $0.currency,
                                                  merchant: $0.merchant, category: $0.category) },
                source: details?.source,
                file: details.flatMap(Self.noteFile),
                link: details?.link.flatMap(URL.init(string:))
            )
        }
    }

    private static func noteFile(_ details: Details) -> NoteFile? {
        guard let path = details.path else { return nil }
        return NoteFile(path: path, covers: NoteFile.covering(from: details.from, to: details.to))
    }
}

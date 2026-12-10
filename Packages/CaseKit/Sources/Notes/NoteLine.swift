import Foundation

enum NoteLine {
    private struct Details: Codable {
        var id: String
        var source: String?
        var link: String?
        var project: String?
        var reminder: String?
        var learned: Bool?
        var path: String?
    }

    private static var pattern: Regex<(Substring, Substring, Substring, Substring, Substring?)> {
        /^- (\d{2}):(\d{2}) · (.*?)(?: <!-- case (\{.*\}) -->)?$/
    }

    static func text(of entry: Entry, in calendar: Calendar) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: entry.at)
        let details = Details(id: entry.id, source: entry.source.stored, link: entry.link?.absoluteString, project: entry.project,
                              reminder: entry.reminder, learned: entry.isLearned ? true : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(details)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "- " + String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0) + " · \(entry.text) <!-- case \(json) -->"
    }

    static func lines(of file: String) -> [String] {
        file.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    }

    static func entries(in file: String, day: Day, name: String, calendar: Calendar) -> [Entry] {
        numbered(lines(of: file), day: day, name: name, calendar: calendar).map(\.entry)
    }

    static func numbered(_ lines: [String], day: Day, name: String, calendar: Calendar) -> [(line: Int, entry: Entry)] {
        var seen: Set<String> = []
        return lines.enumerated().compactMap { number, line in
            let line = line.trimmingCharacters(in: .whitespaces)
            let fallback = "\(name)-\(number + 1)"
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            guard let match = line.wholeMatch(of: pattern), let hour = Int(match.1), let minute = Int(match.2) else {
                let text = line.hasPrefix("- ") ? String(line.dropFirst(2)) : line
                return (number, Entry(id: fallback, at: day.start(in: calendar), text: text))
            }
            let details = match.4.flatMap { try? JSONDecoder().decode(Details.self, from: Data($0.utf8)) }
            let link = details?.link.flatMap(URL.init(string:))
            let id = details.map(\.id).flatMap { !$0.hasPrefix(name + "-") && seen.insert($0).inserted ? $0 : nil } ?? fallback
            return (number, Entry(
                id: id,
                at: day.at(hour: hour, minute: minute, in: calendar),
                text: String(match.3),
                source: NoteSource.reading(details?.source, link: link, path: details?.path),
                link: link,
                project: details?.project,
                reminder: details?.reminder,
                isLearned: details?.learned == true
            ))
        }
    }
}

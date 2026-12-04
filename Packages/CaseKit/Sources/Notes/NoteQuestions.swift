import CaseCore
import CryptoKit
import Foundation
import Safety

/// The questions under a fresh chat's box, from the user's own notes: what's due, what they spent, what a file
/// says. Claude writes them from the last few weeks of notes; until it has, or when it can't be reached, they're
/// built here from the records.
public enum NoteQuestions {
    /// One answer from Claude: the notes, then its instructions.
    public typealias Ask = @Sendable (_ text: String, _ instructions: String) async throws -> String

    /// How many show under the box.
    public static let shown = 3
    /// Longer than this and three don't fit in a row.
    static let longest = 38
    /// How far back notes are read.
    static let window = 30
    /// Most notes sent to Claude, newest kept.
    static let mostNotes = 60

    /// For someone with nothing noted yet: what Case can do.
    public static let starters = ["What can you do for me?", "What can you remember for me?", "How do reminders work?"]

    /// What Claude is shown: today, then the recent notes and what's coming up, secrets hidden. It's also the
    /// key the questions are kept under, so they're asked for again only when it changes.
    public static func input(_ entries: [Entry], today: Day, calendar: Calendar) -> String? {
        let recent = relevant(entries, today: today, calendar: calendar)
        guard !recent.isEmpty else { return nil }
        let lines = recent.map { entry in
            var line = "- \(Day(entry.at, in: calendar)) \(entry.text)"
            var facts: [String] = []
            if let record = entry.record {
                facts.append(record.kind)
                if let merchant = record.merchant { facts.append(merchant) }
                if let amount = entry.amountText { facts.append(amount) }
                if let happens = record.happens { facts.append("on \(happens)") }
            }
            if let file = entry.file { facts.append("file \((file.path as NSString).lastPathComponent)") }
            if !facts.isEmpty { line += " (\(facts.joined(separator: ", ")))" }
            return line
        }
        let day = today.start(in: calendar).formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide))
        let text = "Today is \(day), \(today).\n\nThe user's notes, newest first:\n" + lines.joined(separator: "\n")
        return IDNumbers.hiding(in: Redaction.hidingSecrets(in: text).text)
    }

    /// Claude's questions about the notes, three at most, each about something the notes name. Nil when its
    /// answer has none worth showing.
    public static func ask(_ input: String, using ask: Ask) async -> [String]? {
        guard let answer = try? await ask(input, instructions) else { return nil }
        let questions = Array(parse(answer).filter { isAbout($0, in: input) }.prefix(shown))
        return questions.isEmpty ? nil : questions
    }

    /// Claude's questions, with any it didn't write made up from the records.
    public static func toppedUp(_ written: [String], with built: [String]) -> [String] {
        var questions = written
        for question in built where questions.count < shown && !questions.contains(where: { $0.lowercased() == question.lowercased() }) {
            questions.append(question)
        }
        return questions
    }

    /// Whether a question only names things the notes do: every name in it, a word written with a capital
    /// after the first, is somewhere in them. "When is the Airtel bill due?" isn't, without Airtel in the notes.
    static func isAbout(_ question: String, in input: String) -> Bool {
        let text = input.lowercased()
        let words = question.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).dropFirst()
        return words.allSatisfy { word in
            guard word.first?.isUppercase == true, word != "I", !word.hasPrefix("I'") else { return true }
            let name = word.lowercased().replacing(/'s$/, with: "")
            return text.contains(name)
        }
    }

    /// The questions in Claude's answer: its "- " lines that are short enough, best first.
    static func parse(_ answer: String) -> [String] {
        var seen: Set<String> = []
        return answer.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") || $0.hasPrefix("• ") || $0.first?.isNumber == true }
            .map { $0.replacing(/^([-*•]|\d+[.)])\s+/, with: "").trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"“”"))) }
            .filter { !$0.isEmpty && $0.count <= longest && seen.insert($0.lowercased()).inserted }
    }

    /// Questions built from the records, for when Claude hasn't written any: the next thing due, where the
    /// money went, and the newest file. Filled up with what was saved lately.
    public static func fallback(_ entries: [Entry], today: Day, calendar: Calendar) -> [String] {
        let recent = relevant(entries, today: today, calendar: calendar)
        guard !recent.isEmpty else { return starters }
        var questions: [String] = []
        func add(_ question: String?) {
            guard let question, question.count <= longest, !questions.contains(question), questions.count < shown else { return }
            questions.append(question)
        }

        // The next thing due.
        let due = recent.compactMap { entry in entry.record.flatMap { record in record.happens.map { (entry, record, $0) } } }
            .filter { $0.2 >= today && ["bill", "payment", "task"].contains($0.1.kind.lowercased()) }
            .min { $0.2 < $1.2 }
        if let record = due?.1 {
            add(record.merchant.map { "When is the \($0) \(record.kind.lowercased()) due?" } ?? "What's due this week?")
        }

        // Where the money went: the shop spent at most often, or the month's total.
        let spent = recent.filter { $0.record?.amount != nil && ["purchase", "payment", "bill"].contains($0.record!.kind.lowercased()) }
        let shops = Dictionary(grouping: spent.compactMap(\.record?.merchant), by: { $0 }).mapValues(\.count)
        if let top = shops.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value >= 2 {
            add("How much did I spend at \(top.key)?")
        } else if !spent.isEmpty {
            add("How much did I spend this month?")
        }

        // The newest file.
        if let file = recent.first(where: { $0.file != nil })?.file {
            let name = ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension
            add("What's in \(name)?")
        }

        let savedToday = recent.contains { Day($0.at, in: calendar) == today }
        add(savedToday ? "What did I save today?" : "What did I save this week?")
        add("What did I save this week?")
        return questions
    }

    // MARK: Keeping

    /// Claude's questions, kept with a fingerprint of the notes they were written from, so they're asked for
    /// again only when the notes change or a day passes. The notes themselves aren't copied.
    public struct Kept: Codable, Equatable, Sendable {
        public var key: String
        public var questions: [String]

        public init(for input: String, questions: [String]) {
            key = Self.key(input)
            self.questions = questions
        }

        public func isFor(_ input: String) -> Bool { key == Self.key(input) }

        public static func load(from url: URL = Paths.noteQuestions) -> Kept? {
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
        }

        public func save(to url: URL = Paths.noteQuestions) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(self).write(to: url, options: .atomic)
        }

        /// The instructions are part of it, so questions written under older ones are written again.
        private static func key(_ input: String) -> String {
            SHA256.hash(data: Data((instructions + input).utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// The last month of notes, and anything coming up, newest first.
    private static func relevant(_ entries: [Entry], today: Day, calendar: Calendar) -> [Entry] {
        let since = today.adding(-window, in: calendar)
        return entries
            .filter { Day($0.at, in: calendar) >= since || ($0.record?.happens).map { $0 >= today } == true }
            .sorted { $0.at > $1.at }
            .prefix(mostNotes)
            .map { $0 }
    }

    static let instructions = """
        You suggest the questions shown under the chat box of Case, the user's assistant on their Mac. Case \
        keeps notes on what the user saves: tasks, plans, bills, bookings, files and pages. The user taps a question \
        to ask it, and Case answers it from these notes.

        Write the five questions the user would most want to ask right now about the notes you're given, best first:
        - Each one is about one specific thing in the notes, called by the name the notes use. Never mention \
        anything that isn't in the notes.
        - Prefer what needs doing soon: something due or happening in the next few days. Then money spent. Then what \
        a saved file or plan says.
        - Different topics. Nothing already past and done.
        - Very short: three to six words and under 35 characters, like a search, ending with "?". Shapes, not content: \
        "When is <thing> due?", "What's in <file>?", "Where is <project> at?".
        - Never include a password, PIN, card or account number.

        Reply with exactly five lines, each starting with "- ", and nothing else.
        """
}

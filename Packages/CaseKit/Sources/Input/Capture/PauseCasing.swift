import Foundation

nonisolated enum PauseCasing {
    static func join(_ prefix: [String], tail: String, terms: [String] = []) -> String {
        var pieces: [String] = []
        for piece in prefix + [tail] {
            let piece = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            if pieces.isEmpty {
                pieces.append(piece)
            } else {
                let next = join(&pieces[pieces.count - 1], piece, terms: terms)
                pieces.append(next)
            }
        }
        return pieces.joined(separator: " ")
    }

    static func join(_ previous: inout String, _ next: String, terms: [String]) -> String {
        stripDanglingPeriod(&previous, next)
        return lowerStart(previous, next, terms: terms)
    }

    private static func lowerStart(_ previous: String, _ next: String, terms: [String]) -> String {
        guard !endsSentence(previous), let index = next.firstIndex(where: \.isLetter) else { return next }
        let first = next[index]
        guard first.isASCII, first.isUppercase else { return next }
        guard !keepsCapital(leadingWord(next[index...]), terms: terms) else { return next }
        return next[..<index] + first.lowercased() + next[next.index(after: index)...]
    }

    private static func stripDanglingPeriod(_ previous: inout String, _ next: String) {
        let trimmed = previous.trimmingTrailingWhitespace()
        guard trimmed.hasSuffix("."), !trimmed.hasSuffix("..") else { return }
        let word = trailingWord(trimmed.dropLast()).lowercased()
        guard danglingWords.contains(word), !opensSentence(next) else { return }
        previous = String(trimmed.dropLast()).trimmingTrailingWhitespace()
    }

    private static func trailingWord(_ text: Substring) -> Substring {
        let start = text.lastIndex(where: { !$0.isLetter }).map(text.index(after:)) ?? text.startIndex
        return text[start...]
    }

    private static func opensSentence(_ next: String) -> Bool {
        sentenceOpeners.contains(firstWord(next).lowercased().replacingOccurrences(of: "\u{2019}", with: "'"))
    }

    private static func firstWord(_ text: String) -> Substring {
        guard let index = text.firstIndex(where: \.isLetter) else { return "" }
        return leadingWord(text[index...])
    }

    static func endsSentence(_ prefix: String) -> Bool {
        var stem = Substring(prefix.trimmingTrailingWhitespace())
        while let last = stem.last, "'\"\u{201d}\u{2019})]}\u{ff09}\u{3011}\u{300d}\u{300f}\u{300b}\u{2014}".contains(last) {
            stem = stem.dropLast()
        }
        guard let last = stem.last else { return false }
        return ".?!\u{3002}\u{ff1f}\u{ff01}\u{2026}:;\u{ff1a}\u{ff1b}".contains(last)
    }

    private static func leadingWord(_ text: Substring) -> Substring {
        text.prefix { $0.isLetter || $0 == "'" || $0 == "\u{2019}" }
    }

    static func keepsCapital(_ word: Substring, terms: [String]) -> Bool {
        if word == "I" || word.hasPrefix("I'") || word.hasPrefix("I\u{2019}") { return true }
        if word.filter(\.isUppercase).count >= 2 { return true }
        let lower = word.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return namesTerm(lower, terms: terms) || properNouns.contains(lower)
    }

    private static func namesTerm(_ word: String, terms: [String]) -> Bool {
        terms.contains { term in
            term.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).first.map {
                $0.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") == word
            } ?? false
        }
    }

    // MARK: Lists

    static let properNouns: Set<String> = [
        "amazon", "android", "anthropic", "apple", "april", "arabic", "august", "british", "chinese", "cloudflare", "css",
        "december", "dutch", "elixir", "english", "february", "figma", "french", "friday", "german", "github", "gitlab",
        "greek", "haskell", "hebrew", "hex", "hindi", "html", "india", "iphone", "italian", "italy", "january",
        "japanese", "java", "javascript", "july", "june", "korean", "kotlin", "latin", "linux", "london", "macos",
        "march", "may", "microsoft", "monday", "november", "october", "openai", "paris", "php", "polish", "portuguese",
        "python", "ruby", "russian", "rust", "saturday", "scala", "september", "slack", "spanish", "sql", "sunday",
        "swedish", "swift", "thai", "thursday", "tokyo", "tuesday", "turkish", "typescript", "vercel", "vietnamese",
        "vue", "wednesday",
    ]

    static let danglingWords: Set<String> = [
        "a", "about", "actually", "against", "almost", "although", "among", "an", "and", "any", "anyway", "are", "at",
        "automatically", "basically", "be", "because", "been", "being", "between", "but", "by", "can", "certainly",
        "cleanly", "clearly", "completely", "could", "definitely", "did", "directly", "do", "does", "during", "easily",
        "especially", "every", "exactly", "for", "from", "fully", "generally", "get", "got", "had", "has", "have", "her",
        "his", "however", "if", "in", "into", "is", "its", "keep", "let", "literally", "make", "may", "might", "mostly",
        "must", "my", "nearly", "need", "nor", "obviously", "of", "on", "onto", "or", "our", "particularly", "partly",
        "probably", "properly", "put", "quickly", "rarely", "really", "shall", "should", "simply", "since", "some",
        "store", "surely", "than", "the", "their", "though", "through", "to", "toward", "towards", "truly", "try",
        "unless", "until", "use", "usually", "want", "was", "were", "whether", "which", "while", "will", "with",
        "without", "would",
    ]

    static let sentenceOpeners: Set<String> = [
        "actually", "again", "alright", "also", "and", "anyway", "but", "finally", "first", "he", "here", "hey", "hi",
        "how", "however", "i", "if", "in", "it", "just", "lastly", "let's", "maybe", "meanwhile", "next", "no", "now",
        "oh", "ok", "okay", "or", "otherwise", "so", "somehow", "still", "suddenly", "then", "there", "therefore",
        "these", "they", "this", "those", "thus", "today", "tomorrow", "wait", "we", "well", "what", "when", "where",
        "whether", "which", "why", "yeah", "yes", "yesterday", "yet", "you",
    ]
}

private extension String {
    nonisolated func trimmingTrailingWhitespace() -> String {
        String(reversed().drop(while: \.isWhitespace).reversed())
    }
}

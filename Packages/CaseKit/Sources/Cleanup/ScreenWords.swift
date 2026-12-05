import CaseCore
import Foundation

public nonisolated enum ScreenWords {
    public static let maxTerms = 24
    static let minCharacters = 3
    static let maxCharacters = 32
    static let acronymLengths = 2...6

    static let stoplist: Set<String> = [
        "recent", "sidebar", "settings", "search", "home", "file", "edit", "view", "window", "help",
        "new", "open", "save", "close", "share", "more", "today", "info", "debug", "error", "warn",
        "todo", "fixme", "note", "trace",
    ]

    static let unitSuffixes = [
        "fps", "khz", "mhz", "ghz", "px", "kb", "mb", "gb", "tb", "ms", "hz", "db", "kw", "cm", "mm",
        "km", "kg", "mg", "ml", "ns", "us", "ps", "s", "x", "p", "m", "g", "h", "w", "v", "k", "b",
    ]

    static let documentStoplist: Set<String> = ["untitled", "document", "index", "readme"]

    struct Token {
        var text: String
        var sentenceStart: Bool
    }

    public static func terms(documents: [String], text: String, saved: [VocabularyEntry]) -> [String] {
        var known: [String] = []
        var shortSaved: [String: String] = [:]
        for entry in saved {
            let letters = entry.term.filter(\.isLetter).count
            if (3...4).contains(letters), entry.soundsLike.isEmpty {
                if !CleanupV3Post.isShortEnglishStopword(entry.term), shortSaved[entry.term.lowercased()] == nil {
                    shortSaved[entry.term.lowercased()] = entry.term
                }
            } else {
                known.append(entry.term)
            }
        }
        let knownLower = Set(known.map { $0.lowercased() })
        var out: [String] = []
        func pushUnique(_ candidate: String) {
            if out.count < maxTerms, !knownLower.contains(candidate.lowercased()),
               !out.contains(where: { $0.lowercased() == candidate.lowercased() }) {
                out.append(candidate)
            }
        }
        for document in documents {
            documentTerms(document).forEach(pushUnique)
        }
        extract(text, known: known).forEach(pushUnique)

        if !shortSaved.isEmpty {
            for token in tokens(documents.joined(separator: " ")) + tokens(text) {
                if let canonical = shortSaved.removeValue(forKey: token.text.lowercased()) {
                    if let slot = out.firstIndex(where: { $0.lowercased() == canonical.lowercased() }) {
                        out[slot] = canonical
                    } else if out.count < maxTerms {
                        out.append(canonical)
                    } else {
                        out[out.count - 1] = canonical
                    }
                }
                if CleanupV3Post.isKnownShortTechTerm(token.text), shortSaved.isEmpty { break }
            }
        }
        return out
    }

    static func extract(_ text: String, known: [String]) -> [String] {
        struct Candidate {
            var term: String
            var count: Int
            var tier: Int
            var first: Int
        }
        let known = Set(known.map { $0.lowercased() })
        var candidates: [Candidate] = []
        var slots: [String: Int] = [:]
        for (index, token) in tokens(text).enumerated() {
            let count = token.text.count
            let minimum = isAcronym(token.text) ? acronymLengths.lowerBound : minCharacters
            if !(minimum...maxCharacters).contains(count) || isStopword(token.text)
                || (count <= 4 && CleanupV3Post.isShortEnglishStopword(token.text)) {
                continue
            }
            let tier: Int
            if looksLikeATerm(token) {
                tier = 0
            } else if CleanupV3Post.isKnownShortTechTerm(token.text) {
                tier = 1
            } else {
                continue
            }
            let key = token.text.lowercased()
            if known.contains(key) { continue }
            if let slot = slots[key] {
                candidates[slot].count += 1
                candidates[slot].tier = min(candidates[slot].tier, tier)
            } else {
                slots[key] = candidates.count
                candidates.append(Candidate(term: token.text, count: 1, tier: tier, first: index))
            }
        }
        candidates.sort { left, right in
            if left.count != right.count { return left.count > right.count }
            if left.tier != right.tier { return left.tier < right.tier }
            return left.first < right.first
        }
        return candidates.prefix(maxTerms).map(\.term)
    }

    public static func documentName(_ raw: String) -> String? {
        let withoutTail = (raw.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? raw)
            .trimmingCharacters(in: .whitespaces)
        guard !withoutTail.isEmpty else { return nil }
        var path = Substring(withoutTail)
        if withoutTail.lowercased().hasPrefix("file://") {
            let rest = withoutTail.dropFirst(7)
            path = rest.firstIndex(of: "/").map { rest[$0...] } ?? rest
        }
        while let last = path.last, last == "/" || last == "\\" { path = path.dropLast() }
        guard let segment = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last else { return nil }
        let decoded = String(segment).removingPercentEncoding ?? String(segment)
        let cleaned = decoded.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, cleaned != ".", cleaned != "..", cleaned.count <= 128, cleaned.contains(where: \.isLetter) else {
            return nil
        }
        return cleaned
    }

    static func documentTerms(_ name: String) -> [String] {
        var found: [String] = []
        let parts = name.split(separator: ".").map(String.init)
        if let stem = parts.first {
            let count = stem.count
            if (minCharacters...maxCharacters).contains(count), !documentStoplist.contains(stem.lowercased()),
               !isStopword(stem), !(count <= 4 && CleanupV3Post.isShortEnglishStopword(stem)),
               looksLikeATerm(Token(text: stem, sentenceStart: false)) || CleanupV3Post.isKnownShortTechTerm(stem) {
                found.append(stem)
            }
        }
        for ext in parts.dropFirst() where CleanupV3Post.isKnownShortTechTerm(ext) && !found.contains(where: { $0.lowercased() == ext.lowercased() }) {
            found.append(ext)
        }
        return found
    }

    static func tokens(_ text: String) -> [Token] {
        let characters = Array(text)
        var tokens: [Token] = []
        var begin: Int?
        var inCJK: Bool?
        func push(_ start: Int, _ end: Int) {
            var lower = start, upper = end
            while lower < upper, ".-_".contains(characters[lower]) { lower += 1 }
            while upper > lower, ".-_".contains(characters[upper - 1]) { upper -= 1 }
            guard lower < upper else { return }
            tokens.append(Token(text: String(characters[lower..<upper]), sentenceStart: atSentenceStart(characters, lower)))
        }
        for (index, character) in characters.enumerated() {
            if character.isLetter || character.isNumber {
                let cjk = isCJK(character)
                if let start = begin, let was = inCJK, was != cjk {
                    push(start, index)
                    begin = index
                } else if begin == nil {
                    begin = index
                }
                inCJK = cjk
                continue
            }
            if ".-_".contains(character) {
                if inCJK == true {
                    if let start = begin { push(start, index) }
                    begin = nil
                    inCJK = nil
                } else if begin == nil {
                    begin = index
                }
                continue
            }
            if let start = begin { push(start, index) }
            begin = nil
            inCJK = nil
        }
        if let start = begin { push(start, characters.count) }
        return tokens
    }

    static func atSentenceStart(_ characters: [Character], _ start: Int) -> Bool {
        var index = start - 1
        while index >= 0 {
            let character = characters[index]
            if character == "\n" || character == "\r" || character == "\r\n" { return true }
            if character.isWhitespace {
                index -= 1
                continue
            }
            return ".!?。！？".contains(character)
        }
        return true
    }

    static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x1100...0x11FF, 0x2E80...0x2FDF, 0x3040...0x30FF, 0x3100...0x312F, 0x3130...0x318F,
                 0x31A0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA960...0xA97F, 0xAC00...0xD7FF,
                 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x2FA1F:
                true
            default:
                false
            }
        }
    }

    static func isAcronym(_ text: String) -> Bool {
        var letters = 0
        for character in text {
            guard character.isLetter, character.isUppercase else { return false }
            letters += 1
        }
        return acronymLengths.contains(letters)
    }

    static func isStopword(_ text: String) -> Bool {
        stoplist.contains(text.lowercased())
    }

    static func looksLikeATerm(_ token: Token) -> Bool {
        let characters = Array(token.text)
        let letters = characters.filter(\.isLetter).count
        guard letters > 0 else { return false }
        if characters.contains(where: { $0.isASCII && $0.isNumber }) { return plausibleDigits(characters) }
        if isAcronym(token.text) { return true }
        if characters.filter(\.isUppercase).count == letters { return false }
        if characters.dropFirst().contains(where: \.isUppercase) { return true }
        if CleanupV3Post.isTechnicalKebab(token.text) { return true }
        return characters[0].isUppercase && !token.sentenceStart
    }

    static func plausibleDigits(_ characters: [Character]) -> Bool {
        let length = characters.count
        let digits = characters.filter { $0.isASCII && $0.isNumber }.count
        let letters = characters.filter(\.isLetter).count
        guard digits > 0, letters > 0 else { return false }
        if characters.allSatisfy(\.isHexDigit) { return false }
        let lower = String(characters).lowercased()
        if ordinal(lower) || timeOfDay(lower) || unit(lower) { return false }
        if digits * 3 > length * 2 { return false }
        let uppercase = characters.contains(where: \.isUppercase)
        if !uppercase, digits * 2 >= length { return false }
        if length > 12, uppercase, characters.contains(where: \.isLowercase) { return false }
        return true
    }

    private static func strip(_ lower: String, suffixes: [String], allowing extra: String) -> Bool {
        suffixes.contains { suffix in
            guard lower.hasSuffix(suffix) else { return false }
            let prefix = lower.dropLast(suffix.count)
            return !prefix.isEmpty && prefix.allSatisfy { ($0.isASCII && $0.isNumber) || extra.contains($0) }
                && prefix.contains { $0.isASCII && $0.isNumber }
        }
    }

    static func ordinal(_ lower: String) -> Bool { strip(lower, suffixes: ["st", "nd", "rd", "th"], allowing: "") }
    static func timeOfDay(_ lower: String) -> Bool { strip(lower, suffixes: ["am", "pm"], allowing: ".:") }
    static func unit(_ lower: String) -> Bool { strip(lower, suffixes: unitSuffixes, allowing: ".-") }
}

public nonisolated enum ShortTerms {
    public static func isStopword(_ word: String) -> Bool {
        CleanupV3Post.isShortEnglishStopword(word)
    }

    public static func isCorroborated(_ term: String, onScreen: Bool) -> Bool {
        CleanupV3Post.isCorroboratedShortIdentifier(term, onScreen: onScreen)
    }
}

import Foundation

nonisolated enum EnglishCasing {
    static func apply(_ text: String, language: String, terms: [String] = []) -> String {
        guard !text.isEmpty, isEnglish(language) else { return text }
        return apply(text, protected: Set(terms.compactMap(firstCapitalizedWordLowercased)))
    }

    static func isEnglish(_ language: String) -> Bool {
        language.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first?.lowercased() == "en"
    }

    // MARK: Lists

    static let closersAfterTerminal: Set<Character> = ["\"", "'", ")", "]", "}", "\u{201d}", "\u{2019}", "\u{00bb}"]
    static let leadOpenersBeforeAbbreviation: Set<Character> = ["(", "[", "{", "\"", "'", "\u{201c}", "\u{2018}", "\u{00ab}"]
    static let proseSentenceClosers: Set<Character> = [",", "?", "!", ";", ":", "\"", "\u{201d}", ")", "]"]
    static let pronounOpeners: Set<Character> = ["(", "\"", "\u{201c}"]
    static let pronounClosers: Set<Character> = [",", ".", "?", "!", ";", ":", "\"", "\u{201d}", ")"]

    static let abbreviations: Set<String> = [
        "al", "am", "approx", "apr", "apt", "assn", "aug", "ave", "bldg", "blvd", "bros", "ca", "capt",
        "cf", "ch", "cm", "co", "col", "corp", "ct", "dec", "dept", "dr", "ed", "eds", "eg", "est",
        "et", "etc", "ext", "feb", "fig", "figs", "fl", "fri", "ft", "gen", "gov", "hon", "hr", "hrs",
        "ibid", "ie", "inc", "jan", "jr", "jul", "jun", "kg", "km", "lb", "lbs", "llc", "ln", "lt",
        "ltd", "mar", "max", "mg", "mi", "min", "mm", "mon", "mr", "mrs", "ms", "mt", "mx", "no",
        "nos", "nov", "oct", "oz", "plc", "pm", "pp", "prof", "pt", "rd", "rep", "rev", "sat", "sc",
        "sec", "sen", "sep", "sept", "seq", "sgt", "sq", "sr", "st", "ste", "sun", "thu", "thur",
        "thurs", "tue", "tues", "v", "viz", "vol", "vols", "vs", "wed",
    ]

    static let commandLineOnly: Set<String> = [
        "bunx", "chmod", "chown", "journalctl", "kubectl", "mkdir", "npm", "npx", "pnpm", "podman", "pytest", "rustc",
        "rustup", "sudo", "systemctl",
    ]

    static let commandLineSubcommands: Set<String> = [
        "branch", "build", "check", "checkout", "clippy", "clone", "commit", "diff", "fetch", "fmt",
        "install", "log", "merge", "nextest", "pull", "push", "rebase", "run", "stash", "status", "test",
    ]

    static let nonPronounPredecessors: Set<String> = [
        "appendix", "chapter", "char", "const", "f32", "f64", "flag", "for", "i16", "i32", "i64", "i8", "idx", "index",
        "int", "isize", "item", "let", "letter", "mut", "option", "param", "parameter", "part", "section", "size_t",
        "u16", "u32", "u64", "u8", "uint", "usize", "var", "variable", "vol.", "volume",
    ]

    static let pureContinuationWords: Set<String> = [
        "about", "above", "across", "against", "along", "although", "among", "and", "around", "at", "because",
        "before", "behind", "below", "beneath", "beside", "besides", "between", "beyond", "but", "by", "despite",
        "during", "except", "for", "from", "in", "inside", "into", "just", "near", "nor", "of", "off", "on", "onto",
        "or", "outside", "over", "per", "since", "though", "through", "throughout", "to", "toward", "towards",
        "under", "underneath", "unless", "unlike", "until", "unto", "upon", "via", "whereas", "whether", "while",
        "with", "within", "without", "yet",
    ]

    static let danglingContinuationAdverbs: Set<String> = [
        "actually", "basically", "certainly", "definitely", "literally", "maybe", "perhaps", "probably", "really",
        "simply",
    ]

    static let clauseDanglers: Set<String> = [
        "a", "am", "an", "and", "are", "at", "be", "been", "but", "by", "can", "could", "did", "do",
        "does", "for", "from", "had", "has", "have", "he", "i", "if", "in", "into", "is", "it", "it's",
        "may", "might", "must", "my", "of", "on", "or", "our", "she", "should", "that", "the", "their",
        "they", "this", "to", "was", "we", "were", "when", "whether", "which", "while", "who", "will",
        "with", "without", "would", "you", "your",
    ]

    static let sentenceInitialFunctionWords: Set<String> = [
        "and", "but", "for", "he", "here", "i", "it", "nor", "or", "she", "so", "that", "there",
        "these", "they", "this", "those", "we", "yet", "you",
    ]

    // MARK: Words

    struct Span {
        var range: Range<String.Index>
        var lineStart: Bool
        var inCode: Bool
    }

    static func firstCapitalizedWordLowercased(_ term: String) -> String? {
        guard let first = term.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).first,
              first.first?.isUppercase == true else { return nil }
        return asciiLowercased(first)
    }

    static func tokenize(_ text: String) -> [Span] {
        var spans: [Span] = []
        var index = text.startIndex
        var lineStart = true, inFence = false, inInlineCode = false
        while index < text.endIndex {
            let character = text[index]
            if character.isWhitespace {
                if character.isNewline {
                    lineStart = true
                    inInlineCode = false
                }
                index = text.index(after: index)
                continue
            }
            let start = index
            var inCode = inFence || inInlineCode
            while index < text.endIndex, !text[index].isWhitespace {
                if text[index...].hasPrefix("```") {
                    inCode = true
                    inFence.toggle()
                    inInlineCode = false
                    index = text.index(index, offsetBy: 3)
                    continue
                }
                if text[index] == "`", !inFence {
                    if inInlineCode {
                        inCode = true
                        inInlineCode = false
                    } else if hasClosingBacktickOnLine(text[text.index(after: index)...]) {
                        inCode = true
                        inInlineCode = true
                    }
                }
                index = text.index(after: index)
            }
            spans.append(Span(range: start..<index, lineStart: lineStart, inCode: inCode))
            lineStart = false
        }
        return spans
    }

    private static func hasClosingBacktickOnLine(_ rest: Substring) -> Bool {
        for character in rest {
            if character.isNewline { return false }
            if character == "`" { return true }
        }
        return false
    }

    static func apply(_ text: String, protected: Set<String>) -> String {
        let spans = tokenize(text)
        guard !spans.isEmpty else { return text }
        var words = spans.map { String(text[$0.range]) }
        var changed = false

        for index in words.indices where !spans[index].inCode {
            if let recased = recasePronounI(spans, words, index) {
                words[index] = recased
                changed = true
            }
        }
        for index in words.indices.dropFirst() where !spans[index].inCode && !spans[index].lineStart {
            if let lowered = lowercaseStrayContinuation(spans, words, index, isProtected: protected.contains) {
                words[index] = lowered
                changed = true
            }
        }
        for index in words.indices.dropFirst() where !spans[index].inCode && !spans[index - 1].inCode {
            if endsProseSentence(words[index - 1], atLineStart: spans[index - 1].lineStart),
               let capitalized = capitalizeSentenceFollower(words, index) {
                words[index] = capitalized
                changed = true
            }
        }
        guard changed else { return text }

        var out = ""
        var previousEnd = text.startIndex
        for (span, word) in zip(spans, words) {
            out += text[previousEnd..<span.range.lowerBound]
            out += word
            previousEnd = span.range.upperBound
        }
        out += text[previousEnd...]
        return out
    }

    // MARK: The pronoun

    private static let pronounContractions: Set<String> = ["i'm", "i'll", "i've", "i'd", "i’m", "i’ll", "i’ve", "i’d"]

    static func recasePronounI(_ spans: [Span], _ words: [String], _ index: Int) -> String? {
        let token = Substring(words[index])
        let rest = token.drop(while: pronounOpeners.contains)
        let lead = token[..<rest.startIndex]
        let core = trimEnd(rest, pronounClosers)
        let trail = rest[core.endIndex...]

        let isBare = core == "i"
        guard isBare || pronounContractions.contains(String(core)) else { return nil }

        if isBare {
            if (lead.contains("(") && trail.contains(")")) || trail.hasPrefix(":")
                || (spans[index].lineStart && trail == "." && index + 1 < words.count) {
                return nil
            }
            if index > 0 {
                let previous = words[index - 1]
                if let last = previous.last, "=+-*/%<>&|^[{".contains(last) { return nil }
                if previous == "!" || ["!=", "::", "->", "=>"].contains(where: previous.hasSuffix) { return nil }
                let clean = asciiLowercased(previous.drop(while: { "([{\"'\u{201c}\u{2018}".contains($0) }))
                if nonPronounPredecessors.contains(clean) { return nil }
            }
            if index + 1 < words.count {
                let next = words[index + 1]
                if let first = next.first, "=<>+-*/%[]{}&|^".contains(first) { return nil }
                if ["!=", "::", ".."].contains(where: next.hasPrefix) { return nil }
            }
        }
        return lead + "I" + core.dropFirst() + trail
    }

    static func isPronounIToken(_ word: Substring) -> Bool {
        ["I", "I'm", "I'll", "I've", "I'd", "I’m", "I’ll", "I’ve", "I’d"].contains(word)
    }

    // MARK: Stray capitals

    static func isSingleTitleASCIIWord(_ word: Substring) -> Bool {
        let bytes = Array(word.utf8)
        return bytes.count >= 2 && isASCIIUppercase(bytes[0]) && bytes.dropFirst().allSatisfy(isASCIILowercase)
    }

    static func isPureLowercaseProseWord(_ word: Substring) -> Bool {
        let bytes = Array(word.utf8)
        guard let first = bytes.first, let last = bytes.last, isASCIILowercase(first), isASCIILowercase(last) else { return false }
        var apostrophes = 0
        for character in word {
            if character.isASCII, character.isLowercase { continue }
            guard character == "'" || character == "\u{2019}" else { return false }
            apostrophes += 1
            if apostrophes > 1 { return false }
        }
        return true
    }

    static func lowercaseStrayContinuation(_ spans: [Span], _ words: [String], _ index: Int,
                                           isProtected: (String) -> Bool) -> String? {
        guard !spans[index - 1].inCode, index + 1 < words.count, !spans[index + 1].lineStart else { return nil }
        let token = Substring(words[index])
        let (core, trail) = token.hasSuffix(",") ? (token.dropLast(), ",") : (token, "")
        guard isSingleTitleASCIIWord(core) else { return nil }
        let lower = asciiLowercased(core)
        let isPure = pureContinuationWords.contains(lower)
        let isDangling = !isPure && danglingContinuationAdverbs.contains(lower)
        guard isPure || isDangling else { return nil }

        let previous = Substring(words[index - 1])
        let (previousStem, previousHadComma) = previous.hasSuffix(",") ? (previous.dropLast(), true) : (previous, false)
        let previousCore = previousStem.drop(while: { "(\"\u{201c}".contains($0) })
        let previousAtSentenceStart = index - 1 == 0 || spans[index - 1].lineStart
            || (index >= 2 && endsProseSentence(words[index - 2], atLineStart: spans[index - 2].lineStart))
        let previousLower = asciiLowercased(previousCore.replacingOccurrences(of: "\u{2019}", with: "'")[...])
        let previousMultiUpper = previousCore.filter(\.isUppercase).count >= 2
            && previousCore.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "'" || $0 == "\u{2019}" }
        let previousFits = isPureLowercaseProseWord(previousCore) || isPronounIToken(previousCore) || previousMultiUpper
            || (previousAtSentenceStart && isSingleTitleASCIIWord(previousCore)
                && sentenceInitialFunctionWords.contains(previousLower))
        guard previousFits else { return nil }
        if isDangling, previousHadComma || !clauseDanglers.contains(previousLower) { return nil }

        let next = Substring(words[index + 1])
        let nextCore = trimEnd(trimEnd(next.drop(while: { "(\"\u{201c}".contains($0) }), proseSentenceClosers), ["."])
        let nextStartsLower = nextCore.utf8.first.map(isASCIILowercase) ?? false
        let nextMultiUpper = nextCore.filter(\.isUppercase).count >= 2
        guard nextStartsLower || isPronounIToken(nextCore) || nextMultiUpper else { return nil }
        if ["the", "a", "an"].contains(nextCore), index + 2 < words.count, !spans[index + 2].lineStart {
            let afterNext = trimEnd(trimEnd(Substring(words[index + 2]), proseSentenceClosers), ["."])
            if isSingleTitleASCIIWord(afterNext) { return nil }
        }
        if isProtected(lower) { return nil }
        return lower + trail
    }

    // MARK: Sentence starts

    static func endsProseSentence(_ previous: String, atLineStart: Bool) -> Bool {
        let stem = trimEnd(Substring(previous), closersAfterTerminal)
        if stem.hasSuffix("?") || stem.hasSuffix("!") { return !stem.contains("://") }
        if !stem.hasSuffix(".") || stem.hasSuffix("..") || stem.contains("\u{2026}") { return false }
        let clean = stem.dropLast().drop(while: leadOpenersBeforeAbbreviation.contains)
        guard !clean.isEmpty, !clean.hasPrefix("-") else { return false }
        let bytes = Array(clean.utf8)
        if bytes.count == 1, isASCIIAlphabetic(bytes[0]) { return false }
        if atLineStart, bytes.allSatisfy(isASCIIDigit) { return false }
        if clean.contains("."), clean.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
            !$0.isEmpty && $0.utf8.count <= 3 && $0.utf8.allSatisfy(isASCIIAlphabetic)
        }) {
            return false
        }
        return !abbreviations.contains(asciiLowercased(clean))
    }

    static func capitalizeSentenceFollower(_ words: [String], _ index: Int) -> String? {
        let next = Substring(words[index])
        let rest = next.drop(while: { $0 == "\"" || $0 == "\u{201c}" })
        let lead = next[..<rest.startIndex]
        let restNoClose = trimEnd(rest, proseSentenceClosers)
        let core: Substring = if restNoClose.hasSuffix("."), !restNoClose.dropLast().contains(".") {
            restNoClose.dropLast()
        } else {
            restNoClose
        }
        let trail = rest[core.endIndex...]

        guard isPureLowercaseProseWord(core), core != "etc", core != "vs" else { return nil }
        guard !commandLineOnly.contains(String(core)) else { return nil }
        if core == "git" || core == "cargo", index + 1 < words.count,
           words[index + 1].hasPrefix("-") || commandLineSubcommands.contains(words[index + 1]) {
            return nil
        }
        return lead + core.prefix(1).uppercased() + core.dropFirst() + trail
    }

    // MARK: Characters

    private static func trimEnd(_ text: Substring, _ characters: Set<Character>) -> Substring {
        var text = text
        while let last = text.last, characters.contains(last) { text = text.dropLast() }
        return text
    }

    private static func asciiLowercased(_ text: Substring) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { $0.isASCII ? Unicode.Scalar(UInt8(ascii: $0).lowercasedASCII) : $0 }))
    }

    private static func isASCIILowercase(_ byte: UInt8) -> Bool { (0x61...0x7A).contains(byte) }
    private static func isASCIIUppercase(_ byte: UInt8) -> Bool { (0x41...0x5A).contains(byte) }
    private static func isASCIIDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
    private static func isASCIIAlphabetic(_ byte: UInt8) -> Bool { isASCIILowercase(byte) || isASCIIUppercase(byte) }
}

private extension UInt8 {
    init(ascii scalar: Unicode.Scalar) { self = UInt8(scalar.value) }

    var lowercasedASCII: UInt8 { (0x41...0x5A).contains(self) ? self + 0x20 : self }
}

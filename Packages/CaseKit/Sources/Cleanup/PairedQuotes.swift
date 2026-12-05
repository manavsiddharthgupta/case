import Foundation

nonisolated enum PairedQuotes {
    static func apply(_ transcript: String) -> String {
        let chars = Array(transcript.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        var pendingUnquote: (start: Int, end: Int)?
        while index < chars.count {
            let wordStart = index == 0 || !(isAlphanumeric(chars[index - 1]) || "-'’".unicodeScalars.contains(chars[index - 1]))
            if let pending = pendingUnquote, pending.start == index {
                pendingUnquote = nil
                var end = pending.end
                if end < chars.count, ".?!".unicodeScalars.contains(chars[end]),
                   let last = String(out).trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.last,
                   ".?!".unicodeScalars.contains(last) {
                    end += 1
                }
                index = closeQuote(&out, chars, end)
                continue
            }
            if wordStart, pendingUnquote == nil, let end = word(chars, at: index, "quote"),
               let close = unquote(chars, after: end) {
                pendingUnquote = close
                index = openQuote(&out, chars, end)
                continue
            }
            out.append(chars[index])
            index += 1
        }
        return String(out)
    }

    private static func word(_ chars: [Unicode.Scalar], at start: Int, _ word: String) -> Int? {
        var position = start
        for expected in word.unicodeScalars {
            guard position < chars.count, fold(chars[position]) == expected else { return nil }
            position += 1
        }
        return position >= chars.count || !isAlphanumeric(chars[position]) ? position : nil
    }

    private static func unquote(_ chars: [Unicode.Scalar], after from: Int) -> (start: Int, end: Int)? {
        var words = 0
        var index = from
        while index < chars.count {
            if "\n\r".unicodeScalars.contains(chars[index]) { return nil }
            if ".?!".unicodeScalars.contains(chars[index]) {
                let close = skip(chars, index + 1)
                guard words > 0, let end = closeAt(chars, close) else { return nil }
                return (close, end)
            }
            if !isAlphanumeric(chars[index]) {
                index += 1
                continue
            }
            if word(chars, at: index, "end") != nil,
               String(String.UnicodeScalarView(chars[from..<index])).split(whereSeparator: \.isWhitespace).last?.lowercased() == "the" {
                return nil
            }
            if let end = closeAt(chars, index) {
                return (1...12).contains(words) ? (index, end) : nil
            }
            if word(chars, at: index, "quote") != nil || words == 12 { return nil }
            words += 1
            while index < chars.count, isAlphanumeric(chars[index]) || "'’-".unicodeScalars.contains(chars[index]) {
                index += 1
            }
        }
        return nil
    }

    private static func closeAt(_ chars: [Unicode.Scalar], _ index: Int) -> Int? {
        if let end = word(chars, at: index, "unquote") { return end }
        guard let end = word(chars, at: index, "end") else { return nil }
        let quote = skip(chars, end)
        return quote > end ? word(chars, at: quote, "quote") : nil
    }

    private static func openQuote(_ out: inout String.UnicodeScalarView, _ chars: [Unicode.Scalar], _ end: Int) -> Int {
        trimEnd(&out, also: "")
        if let last = out.last, !"\n([\"".unicodeScalars.contains(last) { out.append(" ") }
        out.append("\"")
        return skip(chars, end, also: ",.:")
    }

    private static func closeQuote(_ out: inout String.UnicodeScalarView, _ chars: [Unicode.Scalar], _ end: Int) -> Int {
        trimEnd(&out, also: ",")
        out.append("\"")
        let next = skip(chars, end)
        if next < chars.count, isAlphanumeric(chars[next]) { out.append(" ") }
        return next
    }

    private static func trimEnd(_ out: inout String.UnicodeScalarView, also: String) {
        while let last = out.last, isSpace(last) || also.unicodeScalars.contains(last) { out.removeLast() }
    }

    private static func skip(_ chars: [Unicode.Scalar], _ start: Int, also: String = "") -> Int {
        var index = start
        while index < chars.count, isSpace(chars[index]) || also.unicodeScalars.contains(chars[index]) { index += 1 }
        return index
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace && scalar != "\n" && scalar != "\r"
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    private static func fold(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        let lower = scalar.properties.lowercaseMapping.unicodeScalars
        let single = lower.count == 1 ? lower.first! : scalar
        switch single {
        case "á": return "a"
        case "é": return "e"
        case "í": return "i"
        case "ó": return "o"
        case "ú", "ü": return "u"
        default: return single
        }
    }
}

public enum IDNumbers {
    public static let mark = "•••"

    public static func hiding(in text: String) -> String {
        text.replacing(account) { $0.output.1 + mark }
            .replacing(card) { match in
                let digits = match.output.0.compactMap(\.wholeNumberValue)
                guard passesLuhn(digits) else { return String(match.output.0) }
                return "\(mark) " + digits.suffix(4).map(String.init).joined()
            }
            .replacing(socialSecurity) { _ in mark }
    }

    static func passesLuhn(_ digits: [Int]) -> Bool {
        let sum = digits.reversed().enumerated().reduce(0) { sum, pair in
            let (index, digit) = pair
            guard index % 2 == 1 else { return sum + digit }
            return sum + (digit * 2 > 9 ? digit * 2 - 9 : digit * 2)
        }
        return digits.count >= 13 && sum % 10 == 0
    }

    // MARK: Shapes

    private static var card: Regex<(Substring, Substring?, Substring?)> {
        /\b(?:\d{13,19}|\d{4}([ -])\d{4}\1\d{4}(?:\1\d{1,7})?|\d{4}([ -])\d{6}\2\d{5})\b/
    }
    private static var account: Regex<(Substring, Substring)> { /(?i)(\b(?:a\/c|acct|account)(?:\s*(?:no\.?|number|#))?\s*[:.\-]?\s*)\d[\d ]{6,20}\d/ }
    private static var socialSecurity: Regex<Substring> { /\b\d{3}-\d{2}-\d{4}\b/ }
}

extension Redaction {
    public static func hidingAll(in text: String) -> String {
        IDNumbers.hiding(in: hidingSecrets(in: text).text)
    }
}

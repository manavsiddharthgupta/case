/// Identity, money and health documents. Case can find them, but reading one asks the user first,
/// since its text would go to Claude.
public enum Sensitivity {
    public static func isSensitive(name: String, text: String) -> Bool {
        let name = String(name.lowercased().map { "_-.".contains($0) ? " " : $0 })
        if name.contains(sensitiveName) { return true }
        let start = String(text.prefix(5000))
        return start.contains(sensitiveText) || hasCardNumber(start)
    }

    private static var sensitiveName: Regex<Substring> {
        /\b(?:passport|aadhaa?r|pan card|voter id|driv(?:ing|ers?) licen[cs]e|visa|birth certificate|ssn|social security|tax(?:es)?|itr|form ?16|w ?2|1099|bank statement|account statement|card statement|payslip|pay ?slip|salary|offer letter|kyc|medical|prescription|lab report|blood test|diagnosis|health (?:record|report|insurance)|insurance)\b/
    }

    /// Aadhaar, PAN and US social security numbers, IBANs, and words that only identity, bank and health papers use.
    private static var sensitiveText: Regex<Substring> {
        /\b[2-9]\d{3} \d{4} \d{4}\b|\b[A-Z]{5}\d{4}[A-Z]\b|\b\d{3}-\d{2}-\d{4}\b|\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}\b|(?i:account number|ifsc|date of birth|passport no|diagnosis|prescribed)/
    }

    /// 13 to 19 digits, spaced or dashed, that pass the Luhn check card numbers use.
    static func hasCardNumber(_ text: String) -> Bool {
        text.matches(of: /\b\d(?:[ -]?\d){12,18}\b/).contains { match in
            let digits = match.output.compactMap(\.wholeNumberValue)
            let sum = digits.reversed().enumerated().reduce(0) { sum, pair in
                let (index, digit) = pair
                guard index % 2 == 1 else { return sum + digit }
                return sum + (digit * 2 > 9 ? digit * 2 - 9 : digit * 2)
            }
            return sum % 10 == 0
        }
    }
}

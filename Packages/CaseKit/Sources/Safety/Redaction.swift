/// Hides passwords and keys written out in plain text, like a note with "Password - …" in it, before
/// Claude sees the text. Only the value goes; the label stays, so Claude can still say what's there.
public enum Redaction {
    public static let mark = "[hidden by Case]"

    /// A label, a separator, then the value: "Password - x", "PIN: 1234", "api_key=x", "GPG key passphrase – x".
    private static var labelled: Regex<(Substring, Substring)> { /(?i)(\b(?:password|passwd|pwd|passcode|passphrase|pass phrase|pin|otp|cvv|cvc|secret|api[ _-]?key|access[ _-]?key|token)\b\s*(?:[:=\-–—]|is)\s*)[^\s]+/ }
    /// Phrases where the whole rest of the line is the secret.
    private static var phrases: Regex<(Substring, Substring)> { /(?i)(\b(?:seed phrase|recovery phrase|recovery codes?|backup codes?|mnemonic)\b\s*[:=\-–—]?\s*)[^\n]+/ }
    private static var privateKey: Regex<Substring> { /-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY(?: BLOCK)?-----|\z)/ }

    public static func hidingSecrets(in text: String) -> (text: String, hidden: Int) {
        var hidden = 0
        var result = text.replacing(privateKey) { _ in
            hidden += 1
            return mark
        }
        for pattern in [phrases, labelled] {
            result = result.replacing(pattern) { match in
                hidden += 1
                return match.output.1 + mark
            }
        }
        return (result, hidden)
    }
}

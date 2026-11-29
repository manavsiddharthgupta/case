import Foundation

/// Which addresses Case may open, and keep. Web pages, plus app links that only open or fill something in.
/// Links that run things, reach files or start calls are refused.
public enum LinkPolicy {
    public enum Verdict: Equatable {
        case open(URL)
        case refuse(String)
    }

    public static let appSchemes: Set = [
        "spotify", "slack", "notion", "zoommtg", "whatsapp", "discord", "mailto", "music", "maps", "x-apple.systempreferences",
    ]

    public static func check(_ address: String) -> Verdict {
        var address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if scheme(of: address) == nil { address = "https://" + address }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased() else {
            return .refuse("That isn't a valid address.")
        }
        switch scheme {
        case "http", "https":
            return url.host()?.isEmpty == false ? .open(url) : .refuse("That web address has no site in it.")
        case _ where appSchemes.contains(scheme):
            return .open(url)
        default:
            return .refuse("Case only opens web pages and app links like spotify: or slack:, not \(scheme): links.")
        }
    }

    // MARK: Keeping

    /// A web page's link as a note keeps it, to open the page again later: http and https only, without sign-in
    /// details, tokens, one-time codes or tracking tags. Nil when there's no page to keep.
    public static func forNotes(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parts.host?.isEmpty == false
        else { return nil }
        parts.scheme = scheme
        parts.user = nil
        parts.password = nil
        let query = parts.percentEncodedQueryItems?.filter { isKept($0.name) } ?? []
        parts.percentEncodedQueryItems = query.isEmpty ? nil : query
        // "#section" finds a place on the page; "#access_token=…" carries a sign-in.
        if parts.fragment?.contains("=") == true { parts.fragment = nil }
        if let kept = parts.url, kept.absoluteString.count <= longestKept { return kept }
        parts.percentEncodedQueryItems = nil
        return parts.url.flatMap { $0.absoluteString.count <= longestKept ? $0 : nil }
    }

    /// Past this, a link loses its query, and if that's not enough, isn't kept.
    private static let longestKept = 2_000
    /// Query names that sign someone in or prove who they are, matched whole: "code" in a sign-in link.
    private static let secretNames: Set = ["code", "key", "sig", "sid", "otp", "state", "nonce", "jwt", "pwd", "pass", "auth", "ticket"]
    /// Parts of query names that do the same: "access_token", "X-Amz-Signature", "sessionid".
    private static let secretParts = ["token", "secret", "password", "passwd", "session", "signature", "credential", "apikey", "api_key", "access_key"]
    /// Tags that only tell a site where a click came from.
    private static let trackingNames: Set = ["fbclid", "gclid", "dclid", "msclkid", "igshid", "yclid", "mc_cid", "mc_eid", "_hsenc", "_hsmi"]

    private static func isKept(_ name: String) -> Bool {
        let name = (name.removingPercentEncoding ?? name).lowercased()
        let isSecret = secretNames.contains(name) || secretParts.contains { name.contains($0) }
        let isTracking = name.hasPrefix("utm_") || trackingNames.contains(name)
        return !isSecret && !isTracking
    }

    // MARK: Reading addresses

    /// "spotify:track:1" has a scheme, but "localhost:3000" and "example.com" don't.
    private static func scheme(of address: String) -> String? {
        guard let colon = address.firstIndex(of: ":") else { return nil }
        let candidate = address[..<colon].lowercased()
        let isScheme = candidate.first?.isLetter == true && candidate.allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) }
        let isHostWithPort = (candidate == "localhost" || candidate.contains("."))
            && address[address.index(after: colon)...].first?.isNumber == true
        return isScheme && !isHostWithPort ? candidate : nil
    }
}

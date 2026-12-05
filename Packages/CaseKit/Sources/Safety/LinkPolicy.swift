import Foundation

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
        if parts.fragment?.contains("=") == true { parts.fragment = nil }
        if let kept = parts.url, kept.absoluteString.count <= longestKept { return kept }
        parts.percentEncodedQueryItems = nil
        return parts.url.flatMap { $0.absoluteString.count <= longestKept ? $0 : nil }
    }

    private static let longestKept = 2_000
    private static let secretNames: Set = ["code", "key", "sig", "sid", "otp", "state", "nonce", "jwt", "pwd", "pass", "auth", "ticket"]
    private static let secretParts = ["token", "secret", "password", "passwd", "session", "signature", "credential", "apikey", "api_key", "access_key"]
    private static let trackingNames: Set = ["fbclid", "gclid", "dclid", "msclkid", "igshid", "yclid", "mc_cid", "mc_eid", "_hsenc", "_hsmi"]

    private static func isKept(_ name: String) -> Bool {
        let name = (name.removingPercentEncoding ?? name).lowercased()
        let isSecret = secretNames.contains(name) || secretParts.contains { name.contains($0) }
        let isTracking = name.hasPrefix("utm_") || trackingNames.contains(name)
        return !isSecret && !isTracking
    }

    // MARK: Reading addresses

    private static func scheme(of address: String) -> String? {
        guard let colon = address.firstIndex(of: ":") else { return nil }
        let candidate = address[..<colon].lowercased()
        let isScheme = candidate.first?.isLetter == true && candidate.allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) }
        let isHostWithPort = (candidate == "localhost" || candidate.contains("."))
            && address[address.index(after: colon)...].first?.isNumber == true
        return isScheme && !isHostWithPort ? candidate : nil
    }
}

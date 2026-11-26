import Foundation

/// Which addresses Case may open. Web pages, plus app links that only open or fill something in.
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

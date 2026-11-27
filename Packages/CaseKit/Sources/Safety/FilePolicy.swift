import Foundation

/// Decides which files Case may find, open and read: the user's own files in their home folder, cloud
/// folders and external drives, minus anything secret, hidden or never what they mean.
/// It judges the real location (`..` removed, symlinks followed, any letter case), so a link or an odd
/// spelling can't reach around a rule.
public struct FilePolicy: Sendable {
    public enum Verdict: Equatable, Sendable {
        case allowed
        /// Keys, passwords, wallets and other secrets. Never shown, opened or read.
        case secret
        /// Somewhere Case doesn't go: hidden files, app data, system folders, the inside of an app.
        case outOfReach(String)
        /// Build output, dependencies, caches and app databases. Left out of search.
        case noise
    }

    public static let standard = FilePolicy(home: .homeDirectory)

    public let home: URL
    private let homeParts: [String]
    private var iCloud: URL { home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs") }

    public init(home: URL) {
        self.home = home.standardizedFileURL.resolvingSymlinksInPath()
        homeParts = self.home.pathComponents.map { $0.lowercased() }
    }

    public func check(_ url: URL) -> Verdict {
        let parts = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let lowered = parts.map { $0.lowercased() }

        var inside: ArraySlice<String>
        if lowered.starts(with: homeParts) {
            inside = parts.dropFirst(homeParts.count)
            if inside.first?.lowercased() == "library" {
                let rest = inside.map { $0.lowercased() }
                guard let cloud = FileRules.cloudFolders.first(where: { rest.starts(with: $0) }) else {
                    return .outOfReach("That's app data in Library, not one of the user's files.")
                }
                inside = inside.dropFirst(cloud.count)
            }
        } else if lowered.count > 2, lowered[1] == "volumes" {
            inside = parts.dropFirst(3)
        } else {
            return .outOfReach("Case only works with files in the home folder and on external drives.")
        }
        return Self.verdict(along: Array(inside))
    }

    /// Judges each folder on the way down, then the item itself.
    private static func verdict(along parts: [String]) -> Verdict {
        for (index, part) in parts.enumerated() {
            let name = part.lowercased()
            if isSecret(name) || FileRules.secretFolders.contains(name) { return .secret }
            if name.hasPrefix(".") { return .outOfReach("Case doesn't touch hidden files.") }

            let isItem = index == parts.count - 1
            if isItem {
                return FileRules.noiseExtensions.contains(fileExtension(name)) ? .noise : .allowed
            }
            // A home folder copied from another Mac or a backup drive: its Library is app data too.
            if name == "library", index >= 2, parts[index - 2].lowercased() == "users" {
                return .outOfReach("That's app data in a Library folder, not one of the user's files.")
            }
            if FileRules.packageExtensions.contains(fileExtension(name)) {
                return .outOfReach("That's inside \(part), which is one item, not a folder.")
            }
            if FileRules.junkFolders.contains(name) || FileRules.lowercaseBuildFolders.contains(part) { return .noise }
        }
        return .allowed
    }

    static func isSecret(_ name: String) -> Bool {
        if FileRules.secretNames.contains(name) || FileRules.secretExtensions.contains(fileExtension(name)) { return true }
        if FileRules.secretPrefixes.contains(where: name.hasPrefix) || FileRules.secretSuffixes.contains(where: name.hasSuffix) {
            return true
        }
        let words = String(name.map { "_-.".contains($0) ? " " : $0 })
        return FileRules.secretPhrases.contains(where: words.contains)
    }

    private static func fileExtension(_ name: String) -> String {
        (name as NSString).pathExtension
    }

    /// A private key pasted into a file, whatever the file is called.
    public static func containsSecret(_ text: String) -> Bool {
        ["PRIVATE KEY-----", "PRIVATE KEY BLOCK-----", "aws_secret_access_key"].contains(where: text.contains)
    }

    // MARK: Paths as Claude sees them

    /// How a file is shown to Claude: "~/Documents/a.pdf" or "iCloud Drive/a.pdf". `resolve` turns it back.
    public func shortPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        for (place, short) in [(iCloud.path, "iCloud Drive"), (home.path, "~")] {
            if path == place { return short }
            if path.hasPrefix(place + "/") { return short + path.dropFirst(place.count) }
        }
        return path
    }

    /// Turns a path from Claude (short, full, or relative to home) back into a location.
    public func resolve(_ path: String) -> URL {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        for (short, place) in [("~", home), ("iCloud Drive", iCloud)] {
            if path == short { return place }
            if path.hasPrefix(short + "/") { return place.appending(path: String(path.dropFirst(short.count + 1))) }
        }
        return path.hasPrefix("/") ? URL(filePath: path) : home.appending(path: path)
    }
}

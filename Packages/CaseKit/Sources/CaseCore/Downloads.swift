/// Names browsers give files in Downloads.
public enum Downloads {
    /// Browsers write to a temporary name until the download finishes; hidden files are their working copies.
    public static func isUnfinished(_ name: String) -> Bool {
        let partial = [".crdownload", ".download", ".part", ".partial"]
        return name.hasPrefix(".") || partial.contains { name.lowercased().hasSuffix($0) }
    }
}

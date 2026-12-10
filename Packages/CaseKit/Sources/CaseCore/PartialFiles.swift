public enum PartialFiles {
    public static func isUnfinished(_ name: String) -> Bool {
        let partial = [".crdownload", ".download", ".part", ".partial"]
        return name.hasPrefix(".") || partial.contains { name.lowercased().hasSuffix($0) }
    }
}

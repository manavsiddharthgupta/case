extension StringProtocol {
    /// At most `limit` characters, ending in "…" when cut.
    public func shortened(to limit: Int) -> String {
        count > limit ? prefix(limit - 1) + "…" : String(self)
    }
}

extension StringProtocol {
    public func shortened(to limit: Int) -> String {
        count > limit ? prefix(limit - 1) + "…" : String(self)
    }
}

public enum ClickPolicy {
    private static var risky: Regex<Substring> {
        /(?i)\b(?:send|pay|purchase|order|checkout|check out|book|subscribe|unsubscribe|delete|remove|trash|discard)\b/
    }

    public static func asksFirst(_ label: String) -> Bool {
        label.contains(risky)
    }
}

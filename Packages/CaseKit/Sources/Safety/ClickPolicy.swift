public enum ClickPolicy {
    private static var risky: Regex<Substring> {
        /(?i)\b(?:send|pay|buy|purchase|transfer|withdraw|order|checkout|check out|book|subscribe|unsubscribe|delete|remove|trash|discard|don[’']?t save)\b/
    }

    public static func asksFirst(_ label: String) -> Bool {
        label.contains(risky)
    }
}

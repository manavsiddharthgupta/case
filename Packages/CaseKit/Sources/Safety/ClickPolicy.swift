/// Which clicks ask the user first: buttons that send, pay, buy, delete, submit, sign out or throw away unsaved work
/// ("Don’t Save"). Everything else just happens, since Claude only clicks what the user asked for.
public enum ClickPolicy {
    private static var risky: Regex<Substring> {
        /(?i)\b(?:send|pay|buy|purchase|order|checkout|check out|book|subscribe|unsubscribe|delete|remove|erase|trash|discard|submit|confirm|approve|accept|transfer|withdraw|sign out|log ?out|post|publish|share|install|uninstall|reset|empty|don[’']?t save)\b/
    }

    public static func asksFirst(_ label: String) -> Bool {
        label.contains(risky)
    }
}

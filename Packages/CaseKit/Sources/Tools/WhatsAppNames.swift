import Foundation
import Synchronization

// The names of WhatsApp chats Case has shown Claude, so the notch can say "Sending on WhatsApp to Devansh" when
// Claude uses a chat's id. Kept in memory only, and only names, never messages.
enum WhatsAppNames {
    private static let names = Mutex<[String: String]>([:])
    private static let most = 2000

    static func remember(_ chat: String, as name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard WhatsAppRecipients.isChatID(chat), !name.isEmpty, name != chat else { return }
        names.withLock { names in
            if names.count >= most, names[chat] == nil { names.removeAll() }
            names[chat] = name
        }
    }

    // What to call whoever the user named: a chat id becomes its name, or for a person with no known name their
    // number; anything else is already a name.
    static func shown(_ who: String) -> String {
        let who = who.trimmingCharacters(in: .whitespacesAndNewlines)
        guard WhatsAppRecipients.isChatID(who) else { return who }
        if let name = names.withLock({ $0[who] }) { return name }
        let parts = who.split(separator: "@")
        if parts.count == 2, parts[1] == "s.whatsapp.net", parts[0].allSatisfy(\.isNumber) { return "+" + parts[0] }
        return parts.last == "g.us" ? "a group" : "them"
    }

    static func forget() {
        names.withLock { $0.removeAll() }
    }
}

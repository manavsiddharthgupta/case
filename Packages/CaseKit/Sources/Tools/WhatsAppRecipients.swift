import CaseCore
import Connections
import Foundation

// Finds who the user means on WhatsApp: a person or group by name, a number, or a chat id.
enum WhatsAppRecipients {
    struct Target: Equatable, Sendable {
        var chat: String
        var name: String
        var isGroup: Bool
        // Chats WhatsApp named by the person's hidden id rather than their number, kept as the same person.
        var sameAs: [String] = []

        var chats: [String] { [chat] + sameAs }
    }

    enum Match: Equatable {
        case found(Target)
        case several([Target])
        case nobody
    }

    static let mostChoices = 6

    // ownNumber, like "+919845012345", fills in the country code for a number written without one.
    static func find(_ query: String, contacts: [WhatsAppContact], inbox: WhatsAppInbox, ownNumber: String?) -> Match {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return .nobody }
        let everyone = targets(contacts: contacts, inbox: inbox)
        if query.contains("@") {
            guard isChatID(query) else { return .nobody }
            let known = everyone.first { $0.chats.contains(query) }
            return .found(known ?? Target(chat: query, name: WhatsAppNames.shown(query), isGroup: query.hasSuffix("@g.us")))
        }
        if isNumber(query) {
            guard let digits = fullNumber(query, ownNumber: ownNumber) else { return .nobody }
            let chat = digits + "@s.whatsapp.net"
            return .found(everyone.first { $0.chat == chat } ?? Target(chat: chat, name: "+" + digits, isGroup: false))
        }
        return byName(query, among: everyone)
    }

    // Contacts first, then chats seen only in the inbox. A private chat known only by a hidden id, with the name of
    // exactly one contact, is that contact's.
    static func targets(contacts: [WhatsAppContact], inbox: WhatsAppInbox) -> [Target] {
        var seen: Set<String> = []
        var targets: [Target] = []
        for contact in contacts where seen.insert(contact.chat).inserted {
            targets.append(Target(chat: contact.chat, name: contact.name, isGroup: contact.isGroup))
        }
        for chat in inbox.conversations() where seen.insert(chat.id).inserted {
            guard let name = chat.name ?? chat.last?.senderName else { continue }
            let named = targets.indices.filter { !targets[$0].isGroup && WhatsAppInbox.folded(targets[$0].name) == WhatsAppInbox.folded(name) }
            if chat.id.hasSuffix("@lid"), !chat.isGroup, named.count == 1 {
                targets[named[0]].sameAs.append(chat.id)
            } else {
                targets.append(Target(chat: chat.id, name: name, isGroup: chat.isGroup))
            }
        }
        return targets
    }

    private static func byName(_ query: String, among targets: [Target]) -> Match {
        let wanted = WhatsAppInbox.folded(query).split(separator: " ").map(String.init)
        guard !wanted.isEmpty else { return .nobody }
        let exact = targets.filter { WhatsAppInbox.folded($0.name).split(separator: " ").map(String.init) == wanted }
        let found = exact.isEmpty ? targets.filter { target in
            let words = WhatsAppInbox.folded(target.name).split(separator: " ")
            return wanted.allSatisfy { word in words.contains { $0.hasPrefix(word) } }
        } : exact
        switch found.count {
        case 0: return .nobody
        case 1: return .found(found[0])
        default: return .several(Array(found.prefix(mostChoices)))
        }
    }

    static func isNumber(_ text: String) -> Bool {
        text.filter(\.isNumber).count >= 7 && text.allSatisfy { $0.isNumber || " +-().".contains($0) }
    }

    // The number with its country code, digits only. A number with + or more than 10 digits already has one.
    static func fullNumber(_ text: String, ownNumber: String?) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let digits = String(text.filter(\.isNumber))
        if text.hasPrefix("+") || text.hasPrefix("00") {
            let full = text.hasPrefix("00") ? String(digits.dropFirst(2)) : digits
            return full.count >= 8 ? full : nil
        }
        let local = String(digits.drop { $0 == "0" })
        if local.count > 10 { return local }
        guard local.count >= 7, let country = countryCode(of: ownNumber) else { return nil }
        return country + local
    }

    // WhatsApp numbers are country code then a 10-digit local number in most places Case is used; anything else is a guess,
    // so it's only used when the user's own number has the usual shape.
    private static func countryCode(of number: String?) -> String? {
        guard let digits = number?.filter(\.isNumber), digits.count > 10 else { return nil }
        return String(digits.dropLast(10))
    }

    // A chat's address: a person by number or hidden id, or a group.
    static func isChatID(_ text: String) -> Bool {
        let parts = text.split(separator: "@")
        return parts.count == 2 && !parts[0].isEmpty && ["s.whatsapp.net", "g.us", "lid"].contains(parts[1])
    }
}

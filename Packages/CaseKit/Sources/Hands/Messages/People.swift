import Contacts

/// The user's contacts, for turning a number into a name and a name into a number.
struct People: Sendable {
    struct Person: Sendable, Equatable {
        var name: String
        var nickname: String
        /// Phone numbers first, then email addresses, as written in Contacts.
        var addresses: [String]
    }

    let everyone: [Person]

    /// Nil when the user hasn't allowed Contacts.
    @concurrent
    static func load() async -> People? {
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return nil }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
                    CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        var everyone: [Person] = []
        try? store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let addresses = contact.phoneNumbers.map(\.value.stringValue) + contact.emailAddresses.map { $0.value as String }
            guard !addresses.isEmpty else { return }
            everyone.append(Person(name: name.isEmpty ? contact.organizationName : name, nickname: contact.nickname, addresses: addresses))
        }
        return People(everyone: everyone)
    }

    func name(for address: String) -> String? {
        let key = Self.key(address)
        return everyone.first { $0.addresses.contains { Self.key($0) == key } }?.name
    }

    /// People whose name or nickname has every word asked for, exact matches first.
    func matching(_ query: String) -> [Person] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let found = everyone.filter { person in
            let names = (person.name + " " + person.nickname).lowercased()
            return words.allSatisfy(names.contains)
        }
        let exact = found.filter { $0.name.lowercased() == query.lowercased() || $0.nickname.lowercased() == query.lowercased() }
        return exact.isEmpty ? found : exact
    }

    /// The same number written different ways matches: "+91 98765 43210" and "098765-43210".
    static func key(_ address: String) -> String {
        guard !address.contains("@") else { return address.lowercased().trimmingCharacters(in: .whitespaces) }
        return String(address.filter(\.isNumber).suffix(10))
    }

    static func isAddress(_ text: String) -> Bool {
        text.contains("@") || text.filter(\.isNumber).count >= 7 && text.allSatisfy { $0.isNumber || " +-().".contains($0) }
    }
}

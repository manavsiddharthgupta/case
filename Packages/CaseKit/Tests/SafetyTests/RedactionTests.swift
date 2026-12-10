@testable import Safety
import Testing

struct RedactionTests {
    @Test(arguments: [
        ("Password - Reactdev6", "Password - [hidden by Case]"),
        ("GPG KEY PASSPHRASE - reactdev@123", "GPG KEY PASSPHRASE - [hidden by Case]"),
        ("wifi password: blue-sky 42", "wifi password: [hidden by Case] 42"),
        ("PIN = 0000", "PIN = [hidden by Case]"),
        ("api_key=sk-abc123", "api_key=[hidden by Case]"),
        ("my password is hunter2", "my password is [hidden by Case]"),
        ("Seed phrase: apple river stone moon", "Seed phrase: [hidden by Case]"),
        ("Backup codes - 1234 5678 9012", "Backup codes - [hidden by Case]"),
        ("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----\nafter", "[hidden by Case]\nafter"),
    ])
    func hidesTheSecretButKeepsTheLabel(_ text: String, _ expected: String) {
        #expect(Redaction.hidingSecrets(in: text).text == expected)
    }

    @Test(arguments: [
        "Forgot your password? Reset it here.",
        "Pin this tab to keep it open",
        "The token economy is growing",
        "Useremail - someone@example.com",
    ])
    func leavesOrdinaryTextAlone(_ text: String) {
        let result = Redaction.hidingSecrets(in: text)
        #expect(result.text == text && result.hidden == 0)
    }

    @Test func countsWhatItHid() {
        #expect(Redaction.hidingSecrets(in: "Password - a\nPIN: 1").hidden == 2)
    }
}

struct ClickPolicyTests {
    @Test(arguments: ["Send", "Pay ₹6,240", "Purchase", "Place order", "Checkout", "Book", "Subscribe", "Unsubscribe",
                      "Delete conversation", "Remove", "Move to Trash", "Discard", "Don’t Save", "Don't Save", "Dont Save",
                      "Buy now", "Transfer ₹5,000", "Withdraw"])
    func riskyButtonsAsk(_ label: String) {
        #expect(ClickPolicy.asksFirst(label))
    }

    @Test(arguments: ["Compose", "Inbox 3", "Next", "Reply", "Search", "Settings", "Sender details", "Payment history", "Save",
                      "Submit", "Sign out", "Post", "Share", "Buyer protection"])
    func everydayButtonsDont(_ label: String) {
        #expect(!ClickPolicy.asksFirst(label))
    }
}

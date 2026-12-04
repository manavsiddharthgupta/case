import CaseCore
@testable import Tools
import Testing

/// What a tool call writes to the activity log: everything, with passwords and card numbers hidden wherever they are in it.
struct ToolLogTests {
    @Test func passwordsAreHiddenAtAnyDepth() {
        let input: JSON = ["text": "Password - Reactdev6", "fields": [["value": "Password - Reactdev6"]], "nested": ["note": "Password - Reactdev6"]]
        let kept = Toolbox.hidingSecrets(in: input)
        #expect(kept["text"]?.string == "Password - [hidden by Case]")
        #expect(kept["fields"]?.array?.first?["value"]?.string == "Password - [hidden by Case]")
        #expect(kept["nested"]?["note"]?.string == "Password - [hidden by Case]")
    }

    @Test func everythingElseIsKeptAsItWas() {
        let input: JSON = ["query": "PMS meeting", "limit": 5, "exact": true, "page": .null, "Password - x": "key names stay"]
        #expect(Toolbox.hidingSecrets(in: input) == input)
    }

    @Test func cardNumbersAreHiddenToo() {
        let kept = Toolbox.hidingSecrets(in: ["page": "Pay with card 4111 1111 1111 1111, order 402-1234567-1234567"])
        let text = kept["page"]?.string ?? ""
        #expect(!text.contains("4111 1111 1111 1111"))
        #expect(text.contains("1111"), "the last four stay, to tell cards apart")
        #expect(text.contains("402-1234567-1234567"), "an order number isn't a card")
    }
}

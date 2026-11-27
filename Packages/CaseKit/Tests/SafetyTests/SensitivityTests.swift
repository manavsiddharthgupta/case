@testable import Safety
import Testing

struct SensitivityTests {
    @Test(arguments: [
        "Passport scan.pdf", "aadhaar_card.pdf", "ITR-2025.pdf", "Form16.pdf", "Bank Statement March.pdf",
        "payslip_oct.pdf", "Blood test results.pdf", "Health insurance policy.pdf", "driving-licence.jpg", "W-2 2025.pdf",
    ])
    func identityMoneyAndHealthNamesAsk(_ name: String) {
        #expect(Sensitivity.isSensitive(name: name, text: ""))
    }

    @Test(arguments: ["syntax notes.md", "Taxonomy.pdf", "Visual design.pdf", "Meeting notes.md", "Trip to Goa.pdf"])
    func everydayNamesDoNot(_ name: String) {
        #expect(!Sensitivity.isSensitive(name: name, text: "Notes from the call about the new design."))
    }

    @Test(arguments: [
        "Aadhaar: 2345 6789 0123",
        "PAN ABCDE1234F",
        "SSN 123-45-6789",
        "Paid with 4111 1111 1111 1111",
        "IBAN GB82 WEST 1234 5698 7654 32",
        "IFSC: HDFC0001234",
        "Date of Birth: 14/03/2003",
    ])
    func identityAndBankNumbersInTheTextAsk(_ text: String) {
        #expect(Sensitivity.isSensitive(name: "scan.pdf", text: text))
    }

    @Test func numbersThatAreNotCardsDoNotAsk() {
        #expect(!Sensitivity.hasCardNumber("Order 4111 1111 1111 1112"))
        #expect(!Sensitivity.hasCardNumber("Call 98765 43210"))
        #expect(Sensitivity.hasCardNumber("5500-0000-0000-0004"))
    }
}

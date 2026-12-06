@testable import Brain
import CaseCore
import Foundation
import Testing

struct ClaudeMessageTests {
    @Test func wordsAloneAreOneTextBlock() {
        #expect(ClaudeAgent.content("hi", images: []) == [["type": "text", "text": "hi"]])
    }

    @Test func aScreenshotComesBeforeTheQuestion() {
        let picture = Tool.Image(data: Data([1, 2, 3]), type: "image/jpeg")
        let content = ClaudeAgent.content("what's this?", images: [picture])
        #expect(content == [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": "AQID"]],
            ["type": "text", "text": "what's this?"],
        ])
    }
}

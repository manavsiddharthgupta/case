import CaseCore
import Testing
@testable import Tools

struct CaptureToolsTests {
    @Test(arguments: [
        ([:], "your screen"), (["of": "screen"], "your screen"), (["of": "window"], "this window"), (["app": "Notes"], "Notes"),
        (["of": "window", "app": "Notes"], "Notes"), (["app": ""], "your screen"), (["of": "window", "app": " "], "this window"),
    ] as [(JSON, String)])
    func theStepSaysWhatIsCaptured(input: JSON, what: String) {
        #expect(Toolbox.label(for: "capture_screenshot", input: input) == "Taking a screenshot of \(what)")
        #expect(Toolbox.label(for: "capture_recording", input: input) == "Recording \(what)")
    }

    @Test func anAppThatIsntOpenIsAnError() async {
        for tool in CaptureTools.all {
            let result = await tool.run(["app": "No Such App 4821"])
            #expect(result.isError)
            #expect(result.text == "No Such App 4821 isn't open.")
        }
    }
}

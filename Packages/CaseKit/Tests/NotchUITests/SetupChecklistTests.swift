@testable import NotchUI
import Testing

@MainActor
struct SetupChecklistTests {
    private func rows(done: Int, of count: Int) -> [SetupRow] {
        (0 ..< count).map { index in
            SetupRow(id: "\(index)", title: "\(index)", why: "", state: index < done ? .done("On") : index == done ? .current(action: "Allow") : .later)
        }
    }

    private func shown(done: Int, of count: Int = 9) -> [String] {
        SetupChecklist.shown(rows(done: done, of: count)).map(\.id)
    }

    @Test func atTheStartTheFirstThree() {
        #expect(shown(done: 0) == ["0", "1", "2"])
    }

    @Test func inTheMiddleTheOneBeforeTheCurrentAndTheNext() {
        #expect(shown(done: 1) == ["0", "1", "2"])
        #expect(shown(done: 4) == ["3", "4", "5"])
    }

    @Test func atTheEndTheLastThree() {
        #expect(shown(done: 8) == ["6", "7", "8"])
    }

    @Test func allDoneShowsTheLastThree() {
        #expect(shown(done: 9) == ["6", "7", "8"])
    }

    @Test func threeOrFewerShowAll() {
        #expect(shown(done: 1, of: 3) == ["0", "1", "2"])
        #expect(shown(done: 0, of: 2) == ["0", "1"])
    }
}

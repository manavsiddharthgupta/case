import CaseCore
@testable import NotchUI

extension Exchange {
    // A step running under the answer, for tests and pictures that show Case at work.
    mutating func running(_ label: String?) {
        guard let label else { return }
        start(Step(id: "running-" + label, name: "", label: label))
    }
}

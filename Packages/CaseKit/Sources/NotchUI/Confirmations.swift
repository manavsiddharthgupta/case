import CaseCore
import Foundation
import Observation

@Observable
public final class Confirmations {
    public static let timeout = Duration.seconds(120)
    public static let returnDelay = Duration.milliseconds(500)

    public private(set) var current: Confirmation?
    public private(set) var acceptsReturn = false

    private struct Pending {
        let id: UUID
        let confirmation: Confirmation
        let reply: CheckedContinuation<Bool, Never>
    }

    private var queue: [Pending] = []
    private var currentID: UUID?
    private var timer: Task<Void, Never>?
    private let timeout: Duration
    private let returnDelay: Duration

    public init(timeout: Duration = Confirmations.timeout, returnDelay: Duration = Confirmations.returnDelay) {
        self.timeout = timeout
        self.returnDelay = returnDelay
    }

    public func ask(_ confirmation: Confirmation) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                queue.append(Pending(id: id, confirmation: confirmation, reply: reply))
                showNext()
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, yes: false) }
        }
    }

    public func answer(_ yes: Bool) {
        if let currentID { finish(currentID, yes: yes) }
    }

    public func denyAll() {
        queue.map(\.id).forEach { finish($0, yes: false) }
    }

    @discardableResult
    public func answer(spoken: String) -> Bool {
        guard let current, let yes = SpokenAnswer.parse(spoken, action: current.action) else { return false }
        answer(yes)
        return true
    }

    private func finish(_ id: UUID, yes: Bool) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: index).reply.resume(returning: yes)
        if id == currentID {
            currentID = nil
            showNext()
        }
    }

    private func showNext() {
        guard currentID == nil else { return }
        timer?.cancel()
        acceptsReturn = false
        current = queue.first?.confirmation
        currentID = queue.first?.id
        guard let id = currentID else { return }
        timer = Task {
            try? await Task.sleep(for: returnDelay)
            guard !Task.isCancelled else { return }
            acceptsReturn = true
            try? await Task.sleep(for: timeout - returnDelay)
            guard !Task.isCancelled else { return }
            finish(id, yes: false)
        }
    }
}

nonisolated enum SpokenAnswer {
    private static let no: Set = ["no", "nope", "nah", "don't", "dont", "stop", "cancel", "deny", "wait", "not"]
    private static let yes: Set = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "allow", "confirm", "go", "do"]

    static func parse(_ text: String, action: String) -> Bool? {
        let words = Set(text.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init))
        if !words.isDisjoint(with: no) { return false }
        if !words.isDisjoint(with: yes) || words.contains(action.lowercased()) { return true }
        return nil
    }
}

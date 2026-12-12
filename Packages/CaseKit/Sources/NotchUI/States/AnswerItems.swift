import CaseCore
import Foundation

// An answer as it's shown: Case's words, and its steps gathered into one line per app where they sit together. A step
// running now, one waiting on or answered by the user, and one that made a reminder or note each show on their own.
enum AnswerItem: Equatable, Identifiable {
    case words(String, at: Int)
    case group(StepGroup)
    case helper(Step)
    case working(Step)
    case approval(Step)
    case card(Step)

    var id: String {
        switch self {
        case .words(_, let at): "words \(at)"
        case .group(let group): "group " + group.id
        case .helper(let step), .working(let step), .approval(let step), .card(let step): "step " + step.id
        }
    }

    static func items(of parts: [AnswerPart], working: Bool) -> [AnswerItem] {
        var items: [AnswerItem] = []
        var steps: [Step] = []
        func flush() {
            if !steps.isEmpty { items.append(.group(StepGroup(steps: steps))) }
            steps = []
        }
        for (index, part) in parts.enumerated() {
            switch part {
            case .text(let text):
                flush()
                items.append(.words(text, at: index))
            // A helper is one line however much it does; an approval it asked for shows under that line, never hidden in it.
            case .step(let step) where step.isHelper:
                flush()
                items.append(.helper(step))
                items += (step.inner ?? []).flatMap(\.withInner).filter { $0.approval != nil }.map(AnswerItem.approval)
            case .step(let step) where step.approval != nil:
                flush()
                items.append(.approval(step))
            case .step(let step) where step.state == .running && working:
                flush()
                items.append(.working(step))
            case .step(let step) where step.card != nil && step.state == .done:
                flush()
                items.append(.card(step))
            case .step(let step):
                if let last = steps.last, last.app != step.app { flush() }
                steps.append(step)
            }
        }
        flush()
        return items
    }
}

// Steps next to each other in the same app, read as one line. One step says what it did; several are counted, and
// opening the line shows each in the words one step would use.
struct StepGroup: Equatable, Identifiable {
    var steps: [Step]
    // Counted even when there's one: a helper's steps always read as how many it took.
    var counted = false

    var id: String { steps[0].id }
    var failed: Bool { steps.contains { $0.state == .failed } }
    var opens: Bool { steps.count > 1 }

    // A step with no app is the Mac's own; one made only to show what a tool said has nothing to name.
    var app: String? { steps[0].app ?? (steps[0].name.isEmpty ? nil : "Your Mac") }

    // The line: what one step did, or how many of each kind there were and how many didn't work, in the order they came.
    var phrases: [(text: String, failed: Bool)] {
        guard opens || counted else { return [(Self.lowercasingFirst(Self.line(for: steps[0])), failed)] }
        // Steps counted with the same words are counted together, so two kinds without words of their own are "2 steps".
        var kinds: [(count: Step.Count, done: Int, failed: Int)] = []
        for step in steps {
            let count = step.count ?? Step.Count(one: "%d step", many: "%d steps")
            let index = kinds.firstIndex { $0.count == count } ?? {
                kinds.append((count, 0, 0))
                return kinds.count - 1
            }()
            if step.state == .failed { kinds[index].failed += 1 } else { kinds[index].done += 1 }
        }
        return kinds.flatMap { kind in
            [kind.done > 0 ? (kind.count.said(kind.done), false) : nil,
             kind.failed > 0 ? (kind.count.saidFailed(kind.failed), true) : nil].compactMap(\.self)
        }
    }

    // How one step reads: what its tool said came of it, or what it did.
    static func line(for step: Step) -> String {
        if let outcome = step.outcome { return uppercasingFirst(outcome) }
        let said = step.summary ?? step.label
        return step.state == .failed ? said + " · didn't work" : said
    }

    static func lowercasingFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
    static func uppercasingFirst(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

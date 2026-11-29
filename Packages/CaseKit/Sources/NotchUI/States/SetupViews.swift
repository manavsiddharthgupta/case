import SwiftUI

/// Permission setup: the checklist of what Case needs, a question kept until setup is done, and the card that
/// says Case is ready.
struct SetupView: View {
    var setup: Setup
    var onButton: (SetupButton) -> Void

    var body: some View {
        switch setup {
        case .checklist(let rows): SetupChecklist(rows: rows, onButton: onButton)
        case .held(let question, let detail): SetupHeld(question: question, detail: detail, onButton: onButton)
        case .ready: SetupReady(onButton: onButton)
        }
    }
}

struct SetupChecklist: View {
    var rows: [SetupRow]
    var onButton: (SetupButton) -> Void

    private var doneCount: Int { rows.filter(\.isDone).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Set up Case").font(Theme.title).foregroundStyle(Theme.ink)
                Spacer()
                Text("\(doneCount) of \(rows.count) done").font(Theme.detail).foregroundStyle(Theme.muted)
            }
            ForEach(Self.shown(rows)) { row in line(row) }
        }
    }

    static let rowsShown = 3

    /// Three rows, so the notch stays small: the last one done, the one to act on, and the next. At the start and
    /// the end, the first or last three.
    static func shown(_ rows: [SetupRow]) -> [SetupRow] {
        guard rows.count > rowsShown else { return rows }
        let current = rows.firstIndex { !$0.isDone } ?? rows.count - 1
        let start = min(max(current - 1, 0), rows.count - rowsShown)
        return Array(rows[start ..< start + rowsShown])
    }

    private func line(_ row: SetupRow) -> some View {
        HStack(alignment: .center, spacing: 10) {
            switch row.state {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted).frame(width: Theme.dot)
            case .current, .waiting: StatusDot(color: Theme.accent, pulsing: true)
            case .later: Circle().strokeBorder(Theme.line, lineWidth: 1.5).frame(width: Theme.dot, height: Theme.dot)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(Theme.title).foregroundStyle(isActive(row) ? Theme.ink : Theme.muted)
                Text(row.why).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(2)
            }
            // The text takes the row's room, so it only wraps when it has to; the button keeps its size at the end.
            .frame(maxWidth: .infinity, alignment: .leading)
            switch row.state {
            case .current(let action): Button(action) { onButton(.primary) }.buttonStyle(.primary).fixedSize()
            case .waiting(let action, let sends, let isWatched):
                VStack(alignment: .trailing, spacing: 4) {
                    Button(action) { onButton(sends) }.buttonStyle(.ghost).fixedSize()
                    if isWatched { Text("Waiting…").font(Theme.detail).foregroundStyle(Theme.accent) }
                }
            case .done(let label): Text(label).font(Theme.detail).foregroundStyle(Theme.muted)
            case .later: EmptyView()
            }
        }
        .opacity(row.state == .later ? 0.7 : 1)
    }

    private func isActive(_ row: SetupRow) -> Bool {
        switch row.state {
        case .current, .waiting: true
        case .later, .done: false
        }
    }
}

struct SetupHeld: View {
    var question: String
    var detail: String
    var onButton: (SetupButton) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.questionGap + 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.muted)
                Text(question).font(Theme.body).foregroundStyle(Theme.ink).lineLimit(3)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent, pulsing: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Finish setup first").font(Theme.title).foregroundStyle(Theme.ink)
                    Text(detail).font(Theme.detail).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Continue setup") { onButton(.primary) }.buttonStyle(.primary)
            }
        }
    }
}

struct SetupReady: View {
    var onButton: (SetupButton) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Case is ready").font(Theme.title).foregroundStyle(Theme.ink)
                    HStack(spacing: 5) {
                        Text("Tap")
                        Kbd("⌥⌘")
                        Text("to type · hold to talk")
                    }
                    .font(Theme.detail)
                    .foregroundStyle(Theme.muted)
                }
            }
            HStack {
                Spacer()
                Button("Got it") { onButton(.primary) }.buttonStyle(.ghost)
            }
        }
    }
}

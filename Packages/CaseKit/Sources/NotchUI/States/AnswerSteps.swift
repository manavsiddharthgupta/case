import CaseCore
import SwiftUI

// A way to answer an approval waiting in the chat, where the chat is on screen.
struct ApprovalPrompt {
    var acceptsReturn: Bool
    var onAnswer: (Bool) -> Void
}

// Case stopped to ask; Return and Esc answer it too, as the chat's key line says.
struct ApprovalCard: View {
    var confirmation: Confirmation
    var onAnswer: (Bool) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(confirmation.title).font(Theme.readingStrong).foregroundStyle(Theme.ink).lineLimit(2)
                if let detail = confirmation.detail {
                    Text(detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("Cancel") { onAnswer(false) }.buttonStyle(.ghost)
            Button("Allow") { onAnswer(true) }.buttonStyle(.primary)
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.55)))
    }
}

// What the user said to an approval, kept in the chat.
struct ApprovalLine: View {
    var confirmation: Confirmation
    var allowed: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: allowed ? "checkmark" : "xmark").font(.system(size: 10, weight: .bold))
            Text(allowed ? "Allowed" : "Cancelled")
            Text(([confirmation.title] + [confirmation.detail].compactMap(\.self)).map { "· \($0)" }.joined(separator: " "))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
        }
        .font(Theme.detail)
        .foregroundStyle(allowed ? Theme.accent : Theme.muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line))
        .accessibilityElement(children: .combine)
    }
}

// One step line, the same shape whether it's running, done or failed: "✓ Web · searched “Mysuru train”". Only the mark
// changes: an amber pulse while it runs, a tick once done, a red cross when it didn't work.
struct StepLine: View {
    enum Mark {
        case running, done, failed
    }

    var mark: Mark
    var app: String?
    var words: String
    var small = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            switch mark {
            case .running: StatusDot(color: Theme.accent, pulsing: true).scaleEffect(0.8)
            case .done: Image(systemName: "checkmark").font(.system(size: small ? 8 : 9, weight: .bold)).foregroundStyle(small ? Theme.faint : Theme.muted)
            case .failed: Image(systemName: "xmark").font(.system(size: small ? 8 : 9, weight: .bold)).foregroundStyle(Theme.danger)
            }
            (Text(app.map { $0 + " " } ?? "").foregroundStyle(Theme.ink.opacity(0.8))
                + Text(app == nil ? words : "· " + words).foregroundStyle(mark == .failed && small ? Theme.danger : Theme.muted))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Theme.detail)
        .accessibilityElement(children: .combine)
    }
}

// Steps next to each other in the same app. One step is a line with its sites under it; several are a counted line that
// opens to show each, with its own sites.
struct StepGroupLine: View {
    var group: StepGroup
    @State private var isOpen: Bool

    init(group: StepGroup, isOpen: Bool = false) {
        self.group = group
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if group.opens {
                Button { isOpen.toggle() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Summary(app: group.app, phrases: group.phrases, failed: group.failed)
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? "Hides the steps" : "Shows each step")
                if isOpen { Each(steps: group.steps) }
            } else {
                Summary(app: group.app, phrases: group.phrases, failed: group.failed)
                if let sites = group.steps[0].sites, !sites.isEmpty { SitesRow(sites: sites) }
            }
        }
    }

    // The line itself: the mark, the app, and what was done, with what didn't work in red.
    struct Summary: View {
        var app: String?
        var phrases: [(text: String, failed: Bool)]
        var failed: Bool

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: failed ? "xmark" : "checkmark").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(failed ? Theme.danger : Theme.muted)
                phrases.enumerated().reduce(Text(app.map { $0 + " " } ?? "").foregroundStyle(Theme.ink.opacity(0.8))) { line, item in
                    line + Text((item.offset == 0 ? (app == nil ? "" : "· ") : ", ") + item.element.text)
                        .foregroundStyle(item.element.failed ? Theme.danger : Theme.muted)
                }
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.detail)
            .accessibilityElement(children: .combine)
        }
    }

    // Each step on its own line, as it reads alone, with the sites it found.
    struct Each: View {
        var steps: [Step]

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(steps) { step in
                    let words = StepGroup.line(for: step)
                    StepLine(mark: step.state == .failed ? .failed : .done, app: nil, words: words, small: true)
                    // A page read names its site already; a search's sites are news.
                    if let sites = step.sites, !sites.isEmpty, !sites.allSatisfy(words.contains) {
                        SitesRow(sites: sites).padding(.leading, 14)
                    }
                }
            }
            .padding(.leading, 9)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
            .padding(.leading, 3)
        }
    }
}

// A helper's job as one line: what it's doing while it works, then how many of each step it took, with the sites it
// read; it opens to show every step.
struct HelperLine: View {
    var step: Step
    var working: Bool
    @State private var isOpen: Bool

    init(step: Step, working: Bool, isOpen: Bool = false) {
        self.step = step
        self.working = working
        _isOpen = State(initialValue: isOpen)
    }

    private var inner: [Step] { step.inner ?? [] }
    private var sites: [String] {
        inner.flatMap { $0.sites ?? [] }.reduce(into: [String]()) { seen, site in if !seen.contains(site) { seen.append(site) } }
    }

    var body: some View {
        if step.state == .running && working {
            StepLine(mark: .running, app: step.app,
                     words: StepGroup.lowercasingFirst(inner.last(where: { $0.state == .running })?.label ?? step.label))
        } else {
            let summary = StepGroupLine.Summary(app: step.app, phrases: phrases, failed: step.state == .failed || inner.contains { $0.state == .failed })
            VStack(alignment: .leading, spacing: 6) {
                if inner.isEmpty {
                    summary
                } else {
                    Button { isOpen.toggle() } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            summary
                            Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Theme.faint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Hides the steps" : "Shows each step")
                }
                if isOpen {
                    StepGroupLine.Each(steps: inner)
                } else if !sites.isEmpty {
                    SitesRow(sites: sites)
                }
            }
        }
    }

    // How many of each step it took; one that took none says what it was asked to do.
    private var phrases: [(text: String, failed: Bool)] {
        inner.isEmpty ? [(StepGroup.lowercasingFirst(step.summary ?? step.label), step.state == .failed)]
            : StepGroup(steps: inner, counted: true).phrases
    }
}

// What Case is doing now, in the same shape as a step once done: "● Web · searching “Mysuru train”".
struct WorkingLine: View {
    var step: Step

    var body: some View {
        StepLine(mark: .running, app: step.app, words: StepGroup.lowercasingFirst(step.label)).transition(.opacity)
    }
}

// The sites a web search found: the first few, then how many more.
struct SitesRow: View {
    var sites: [String]
    var fitting = 3

    var body: some View {
        HStack(spacing: 6) {
            ForEach(sites.prefix(fitting), id: \.self) { site in chip(site, globe: true) }
            if sites.count > fitting { chip("+\(sites.count - fitting)", globe: false) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Found on " + sites.joined(separator: ", "))
    }

    private func chip(_ text: String, globe: Bool) -> some View {
        HStack(spacing: 5) {
            if globe { Image(systemName: "globe").font(.system(size: 9)).foregroundStyle(Theme.faint) }
            Text(text).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .font(Theme.detail)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.raised, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(Theme.line))
        .fixedSize()
    }
}

// The reminder or note a step made, with a way to open it.
struct StepCardView: View {
    var card: Step.Card
    var onOpen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: card.kind == .reminder ? "bell" : "note.text").font(.system(size: 12)).foregroundStyle(Theme.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title).font(Theme.body).foregroundStyle(Theme.ink).lineLimit(2)
                Text("\(card.kind == .reminder ? "Reminders" : "Notes") · \(card.detail)").font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Open", action: onOpen).buttonStyle(.plain).font(Theme.detail).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
    }
}

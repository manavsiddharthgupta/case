import CaseCore
import SwiftUI

// A way to answer an approval waiting in the chat, where the chat is on screen.
struct ApprovalPrompt {
    var acceptsReturn: Bool
    var onAnswer: (Bool) -> Void
}

// A step in an answer: the approval it waits on or what the user said to it, or what came of it. A step with neither
// shows nothing once it's done; while it runs, the answer's status line says what it's doing.
struct StepView: View {
    var step: Step
    var prompt: ApprovalPrompt?

    var body: some View {
        if let approval = step.approval {
            switch approval.decision {
            case .waiting:
                if let prompt { ApprovalCard(confirmation: approval.confirmation, onAnswer: prompt.onAnswer) }
            case .allowed, .cancelled:
                ApprovalLine(confirmation: approval.confirmation, allowed: approval.decision == .allowed)
            }
        }
        if let outcome = step.outcome {
            StepLine(app: step.app, outcome: outcome, failed: step.state == .failed)
        }
    }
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

// What came of a step, like "WhatsApp · sent to Mom"; red with an × when it didn't work.
struct StepLine: View {
    var app: String?
    var outcome: String
    var failed: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: failed ? "xmark" : "checkmark").font(.system(size: 9, weight: .bold))
                .foregroundStyle(failed ? Theme.danger : Theme.muted)
            if let app {
                Text(app).foregroundStyle(failed ? Theme.danger : Theme.ink.opacity(0.8))
                Text("· " + outcome).foregroundStyle(failed ? Theme.danger : Theme.muted)
            } else {
                Text(outcome).foregroundStyle(failed ? Theme.danger : Theme.muted)
            }
        }
        .font(Theme.detail)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

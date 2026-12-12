import CaseCore
import SwiftUI

// An answer cut where its moments happened: the text Case had written so far, then what happened, then the rest.
enum AnswerPiece: Equatable, Identifiable {
    case text(String, at: Int)
    case moment(Exchange.Moment)

    var id: String {
        switch self {
        case .text(_, let at): "text \(at)"
        case .moment(let moment): moment.id.uuidString
        }
    }

    static func pieces(of answer: String, around moments: [Exchange.Moment]) -> [AnswerPiece] {
        var pieces: [AnswerPiece] = []
        var start = 0
        for moment in moments.sorted(by: { $0.after < $1.after }) {
            let end = min(max(moment.after, start), answer.count)
            if end > start { pieces.append(.text(slice(answer, start, end), at: start)) }
            pieces.append(.moment(moment))
            start = end
        }
        if answer.count > start { pieces.append(.text(slice(answer, start, answer.count), at: start)) }
        return pieces
    }

    private static func slice(_ text: String, _ start: Int, _ end: Int) -> String {
        String(text.dropFirst(start).prefix(end - start))
    }
}

// The notch's way to answer an approval waiting in the chat. The window's copy of the chat shows it once answered.
struct ApprovalPrompt {
    var acceptsReturn: Bool
    var onAnswer: (Bool) -> Void
}

struct MomentView: View {
    var moment: Exchange.Moment
    var prompt: ApprovalPrompt?

    var body: some View {
        switch moment.kind {
        case .approval(let confirmation, .waiting):
            if let prompt { ApprovalCard(confirmation: confirmation, onAnswer: prompt.onAnswer) }
        case .approval(let confirmation, let decision):
            ApprovalLine(confirmation: confirmation, allowed: decision == .allowed)
        case .sent(let message):
            SentBubble(message: message)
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

// A message Case sent, on the right like the user's own message in a chat.
struct SentBubble: View {
    var message: SentMessage

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text(message.text)
                .font(Theme.reading)
                .foregroundStyle(Theme.ink)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Theme.accent.opacity(0.16), in: UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14,
                                                                                   bottomTrailingRadius: 4, topTrailingRadius: 14))
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                Text("Sent to \(message.to) on \(message.app)")
            }
            .font(Theme.detail)
            .foregroundStyle(Theme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .accessibilityElement(children: .combine)
    }
}

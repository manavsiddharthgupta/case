import CaseCore
import SwiftUI

struct ConfirmView: View {
    var confirmation: Confirmation
    var acceptsReturn: Bool
    var onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(confirmation.title).font(Theme.title).foregroundStyle(Theme.ink)
                    if let detail = confirmation.detail {
                        Text(detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Kbd("↩")
                    Text("allow")
                    Kbd("esc")
                    Text("cancel · or hold")
                    Kbd("⌥⌘")
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.muted)
                .opacity(acceptsReturn ? 1 : 0.6)
                Spacer()
                Button("Cancel") { onAnswer(false) }.buttonStyle(.ghost)
                Button("Allow") { onAnswer(true) }.buttonStyle(.primary)
            }
        }
    }
}

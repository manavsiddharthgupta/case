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
                        Text(detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(3)
                    }
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Kbd("↩")
                    Text(confirmation.action.lowercased())
                    Kbd("esc")
                    Text("no · or hold")
                    Kbd("⌥⌘")
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.muted)
                .opacity(acceptsReturn ? 1 : 0.6)
                Spacer()
                Button("Deny") { onAnswer(false) }.buttonStyle(.ghost)
                Button(confirmation.action) { onAnswer(true) }.buttonStyle(.primary)
            }
        }
    }
}

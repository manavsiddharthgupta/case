import SwiftUI

/// The black shape hanging from the notch. It rests notch-sized and grows to fit what it shows.
struct NotchView: View {
    let model: NotchModel
    let confirmations: Confirmations
    var onSize: (CGSize) -> Void

    private var isResting: Bool { model.mode == .resting && confirmations.current == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: model.notchSize.height)
            if !isResting {
                content
                    .padding([.horizontal, .bottom], Theme.padding)
                    .padding(.top, 4)
                    .frame(width: Theme.width, alignment: .leading)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(minWidth: model.notchSize.width + Theme.ear * 2)
        .overlay(alignment: .topTrailing) {
            if isResting {
                CaseMark()
                    .frame(width: 12, height: 12)
                    .frame(height: model.notchSize.height)
                    .padding(.trailing, 13)
            }
        }
        .background(Theme.surface, in: UnevenRoundedRectangle(
            bottomLeadingRadius: isResting ? Theme.restingCorner : Theme.corner,
            bottomTrailingRadius: isResting ? Theme.restingCorner : Theme.corner))
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size, action: onSize)
        .animation(Theme.motion, value: model.mode)
        .animation(Theme.motion, value: confirmations.current)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.mode {
            case .resting: EmptyView()
            case .listening, .typing, .conversation: ChatCard(model: model)
            case .hint(let text): HintView(text: text)
            case .notice(let notice): NoticeView(notice: notice, onUndo: model.onClose)
            case .meeting(let meeting): MeetingView(meeting: meeting, onEnd: model.onClose)
            case .setup(let setup): SetupView(setup: setup, onAction: model.onSetupAction)
            }
            if let confirmation = confirmations.current {
                ConfirmView(confirmation: confirmation, acceptsReturn: confirmations.acceptsReturn, onAnswer: confirmations.answer)
            }
        }
    }
}

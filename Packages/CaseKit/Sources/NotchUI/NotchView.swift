import SwiftUI

/// The black shape hanging from the notch. At rest it's just the notch; it grows to fit what it shows.
struct NotchView: View {
    let model: NotchModel
    let confirmations: Confirmations
    var onSize: (CGSize) -> Void

    /// The pointer is over the notch while a meeting records, which opens its Pause and Stop.
    @State private var pointing = false

    init(model: NotchModel, confirmations: Confirmations, pointing: Bool = false, onSize: @escaping (CGSize) -> Void) {
        self.model = model
        self.confirmations = confirmations
        self.onSize = onSize
        _pointing = State(initialValue: pointing)
    }
    @State private var leaving: Task<Void, Never>?

    private var isResting: Bool {
        model.mode == .resting && confirmations.current == nil && model.reminder == nil && model.meetingNotes == nil
    }
    /// A meeting's dot and time, with nothing else to show.
    private var showsWings: Bool { isResting && model.recording != nil && !pointing }
    private var showsOffer: Bool { isResting && model.offer != nil && model.recording == nil }
    private var opensRecording: Bool { isResting && model.recording != nil && pointing }
    /// Without a notch to sit in, a resting Case would just be a black bar, so it hides. A meeting being recorded
    /// still shows.
    private var isHidden: Bool { isResting && model.recording == nil && model.offer == nil && !model.hasNotch }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsWings, let recording = model.recording {
                RecordingWings(recording: recording, level: model.meetingLevel, notch: model.notchSize)
                    .transition(.opacity)
            } else if showsOffer, let offer = model.offer {
                MeetingOfferWings(offer: offer, notch: model.notchSize, onTake: model.onOfferTake, onDismiss: model.onOfferDismiss)
                    .transition(.opacity)
            } else {
                Color.clear.frame(height: model.notchSize.height)
            }
            if opensRecording, let recording = model.recording {
                RecordingPanel(recording: recording, level: model.meetingLevel, onPause: model.onMeetingPause, onResume: model.onMeetingResume,
                               onStop: model.onMeetingStop)
                    .padding([.horizontal, .bottom], Theme.padding)
                    .padding(.top, Theme.contentTop)
                    .frame(width: Self.recordingWidth)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else if !isResting {
                content
                    .padding([.horizontal, .bottom], Theme.padding)
                    .padding(.top, Theme.contentTop)
                    .frame(width: Theme.width, alignment: .leading)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(minWidth: model.notchSize.width)
        .contentShape(Rectangle())
        .onHover(perform: point)
        .background(isHidden ? .clear : Theme.surface, in: UnevenRoundedRectangle(
            bottomLeadingRadius: isResting && !opensRecording ? Theme.restingCorner : Theme.corner,
            bottomTrailingRadius: isResting && !opensRecording ? Theme.restingCorner : Theme.corner))
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size, action: onSize)
        .animation(Theme.motion, value: model.mode)
        .animation(Theme.motion, value: confirmations.current)
        .animation(Theme.motion, value: model.reminder)
        .animation(Theme.motion, value: model.recording)
        .animation(Theme.motion, value: pointing)
        .animation(Theme.motion, value: model.offer)
        .animation(Theme.motion, value: model.meetingNotes)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    /// Wide enough for the call's name, its time, and Pause and Stop.
    static let recordingWidth: CGFloat = 340

    /// Opens at once; closes a moment after the pointer leaves, so passing over the edge doesn't flicker it.
    private func point(_ inside: Bool) {
        leaving?.cancel()
        if inside {
            pointing = model.recording != nil
        } else {
            leaving = Task {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { pointing = false }
            }
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let recording = model.recording {
                RecordingRow(recording: recording, level: model.meetingLevel, onPause: model.onMeetingPause, onResume: model.onMeetingResume,
                             onStop: model.onMeetingStop)
                Divider().overlay(Theme.line)
            } else if let offer = model.offer {
                OfferRow(offer: offer, onTake: model.onOfferTake, onDismiss: model.onOfferDismiss)
                Divider().overlay(Theme.line)
            }
            if let card = model.meetingNotes {
                MeetingNotesCardView(card: card, onOpen: model.onOpenMeetingNotes)
                if model.reminder != nil || model.mode != .resting || confirmations.current != nil { Divider().overlay(Theme.line) }
            }
            if let card = model.reminder {
                ReminderView(card: card, onSnooze: { model.onReminderSnooze(card.id) }, onDone: { model.onReminderDone(card.id) })
                if model.mode != .resting || confirmations.current != nil { Divider().overlay(Theme.line) }
            }
            switch model.mode {
            case .resting: EmptyView()
            case .listening, .typing, .conversation: ChatCard(model: model)
            case .hint(let text): HintView(text: text)
            case .notice(let notice): NoticeView(notice: notice, onUndo: model.onNoticeUndo)
            case .setup(let setup): SetupView(setup: setup, onButton: model.onSetup)
            }
            if let confirmation = confirmations.current {
                ConfirmView(confirmation: confirmation, acceptsReturn: confirmations.acceptsReturn, onAnswer: confirmations.answer)
            }
        }
    }
}

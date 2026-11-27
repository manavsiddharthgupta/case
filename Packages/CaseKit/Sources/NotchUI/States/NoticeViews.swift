import SwiftUI

struct NoticeView: View {
    var notice: Notice
    var onUndo: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusDot(color: Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(Text("Saved:").foregroundStyle(Theme.accent)) \(notice.title)")
                    .font(Theme.title)
                    .foregroundStyle(Theme.ink)
                Text(notice.detail).font(Theme.detail).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Undo", action: onUndo).buttonStyle(.ghost)
        }
    }
}

struct ReminderView: View {
    var card: ReminderCard
    var onSnooze: () -> Void
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent, pulsing: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title).font(Theme.title).foregroundStyle(Theme.ink).lineLimit(3)
                    Text(card.detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(4)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Snooze 10 min", action: onSnooze).buttonStyle(.ghost)
                Button("Done", action: onDone).buttonStyle(.primary)
            }
        }
    }
}

struct MeetingView: View {
    var meeting: Meeting
    var onEnd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.danger, pulsing: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.title).font(Theme.title).foregroundStyle(Theme.ink)
                    Text(meeting.detail).font(Theme.detail).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(timerInterval: meeting.started...Date.distantFuture, countsDown: false)
                    .font(Theme.detail)
                    .foregroundStyle(Theme.muted)
                    .frame(width: 44, alignment: .trailing)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Pause") {}.buttonStyle(.ghost)
                Button("End & summarize", action: onEnd).buttonStyle(.danger)
            }
        }
    }
}

struct SetupView: View {
    var setup: Setup
    var onAction: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusDot(color: Theme.accent, pulsing: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(setup.title).font(Theme.title).foregroundStyle(Theme.ink)
                Text(setup.detail).font(Theme.detail).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button(setup.action, action: onAction).buttonStyle(.primary)
        }
    }
}

import AppKit
import CaseCore
import SwiftUI

struct RemindersPage: View {
    let window: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Reminders", detail: "What Case will remind you of. Ask Case to add one.") { EmptyView() }
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !window.remindersAllowed {
                            HStack(spacing: 6) {
                                Text("Case can't see your reminders.").foregroundStyle(Theme.muted)
                                LinkText(title: "Allow Reminders ↗", color: Theme.accent, action: window.onAllowReminders)
                            }
                            .font(WindowStyle.label)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else if window.reminders.isEmpty {
                            Text("Nothing to do. Say “remind me to call Rahul at 6” to Case.")
                                .font(WindowStyle.label).foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            VStack(alignment: .leading, spacing: 26) {
                                ForEach(window.reminderDays) { day in
                                    ReminderDaySection(day: day, focused: window.focusedReminder, onDone: window.onCompleteReminder)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: window.reminders.map(\.id), initial: true) { _, ids in focus(scroller, ids) }
            }
        }
        .onDisappear { window.focusedReminder = nil }
    }

    private func focus(_ scroller: ScrollViewProxy, _ ids: [String]) {
        guard let id = window.focusedReminder, ids.contains(id) else { return }
        withAnimation(.smooth) { scroller.scrollTo(id, anchor: .center) }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.smooth(duration: 0.6)) { if window.focusedReminder == id { window.focusedReminder = nil } }
        }
    }
}

private struct ReminderDaySection: View {
    var day: ReminderDay
    var focused: String?
    var onDone: (ReminderRow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: day.title, detail: day.title == day.date ? nil : day.date)
                .padding(.bottom, 4)
            VStack(spacing: 0) {
                ForEach(day.rows) { row in
                    ReminderRowView(row: row, isFocused: row.id == focused) { onDone(row) }
                        .id(row.id)
                }
            }
            .padding(.horizontal, -16)
        }
    }
}

private struct ReminderRowView: View {
    var row: ReminderRow
    var isFocused = false
    var onDone: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button(action: onDone) {
                Image(systemName: row.isDone ? "checkmark.circle.fill" : hovered ? "checkmark.circle" : "circle")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(row.isDone ? Theme.muted : hovered ? Theme.accent : Theme.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isDone ? "Mark \(row.title) as not done" : "Mark \(row.title) as done")
            .help(row.isDone ? "Mark as not done" : "Mark as done")
            Text(row.title).font(Theme.reading).tracking(Theme.readingTracking)
                .foregroundStyle(row.isDone ? Theme.faint : Theme.readingInk)
                .strikethrough(row.isDone, color: Theme.faint)
            Spacer(minLength: 8)
            if row.isDone {
                Text("Done").font(.system(size: 12)).foregroundStyle(Theme.faint)
            } else {
                if row.isRepeating {
                    Image(systemName: "repeat").font(.system(size: 10)).foregroundStyle(Theme.faint)
                }
                if let due = row.due {
                    Text(due).font(.system(size: 12)).foregroundStyle(row.isLate ? Theme.accent : Theme.muted)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(isFocused ? WindowStyle.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .rowDivider()
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(.smooth(duration: 0.18), value: row.isDone)
    }
}

extension View {
    fileprivate func rowDivider() -> some View {
        overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1).padding(.leading, 16) }
    }
}

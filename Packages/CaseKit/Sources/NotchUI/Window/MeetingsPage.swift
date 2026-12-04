import SwiftUI

/// Every meeting Case took notes in, day by day, and one opened: its notes first, what to do next with a Remind
/// button each, and what was said a click away. Laid out like a notes app for meetings, in Case's Darkroom look.
struct MeetingsPage: View {
    @Bindable var window: WindowModel
    @State private var search = ""

    var body: some View {
        if let id = window.openMeeting, let meeting = window.meetings.first(where: { $0.id == id }) {
            OpenMeeting(meeting: meeting, window: window) { window.openMeeting = nil }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Meetings", detail: "Notes from your calls, written by Case") {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.faint)
                        TextField("Search meetings", text: $search)
                            .textFieldStyle(.plain)
                            .font(WindowStyle.label)
                            .foregroundStyle(Theme.ink)
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 210, height: 32)
                    .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                    Button(action: window.onTakeNotes) {
                        Label("Take notes", systemImage: "waveform")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                    }
                    .buttonStyle(.plain)
                    .help("Take notes for a meeting in a room")
                }
            }
            let meetings = shown
            if meetings.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    SoundBars(level: 0.5, color: Theme.accent)
                    Text(search.isEmpty ? "No meetings yet. Join a call on Meet, Zoom or Teams and Case takes the notes."
                         : "No meetings match “\(search)”.")
                        .font(WindowStyle.label)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        ForEach(Self.groups(meetings, now: window.now(), calendar: .current), id: \.title) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.title.uppercased())
                                    .font(Theme.detail)
                                    .tracking(Theme.detailTracking * 2)
                                    .foregroundStyle(Theme.faint)
                                    .padding(.bottom, 4)
                                VStack(spacing: 0) {
                                    ForEach(group.meetings) { meeting in
                                        MeetingListRow(meeting: meeting) { window.openMeeting = meeting.id }
                                            .contextMenu {
                                                if meeting.state != .recording {
                                                    Button("Delete Meeting", role: .destructive) { window.onDeleteMeeting(meeting.id) }
                                                }
                                            }
                                    }
                                }
                                .padding(.horizontal, -14)
                            }
                        }
                    }
                    .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var shown: [MeetingRow] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return window.meetings }
        return window.meetings.filter { meeting in
            let text = ([meeting.title, meeting.app ?? "", meeting.summary ?? ""] + meeting.people + meeting.actions.map(\.text)
                + meeting.sections.flatMap { [$0.heading] + $0.points }).joined(separator: " ").lowercased()
            return words.allSatisfy(text.contains)
        }
    }

    /// Today, Yesterday, then the day's name within the week, then the date.
    static func groups(_ meetings: [MeetingRow], now: Date, calendar: Calendar) -> [(title: String, meetings: [MeetingRow])] {
        var groups: [(title: String, meetings: [MeetingRow])] = []
        let today = calendar.startOfDay(for: now)
        for meeting in meetings {
            let day = calendar.startOfDay(for: meeting.start)
            let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            let title = switch daysAgo {
            case ..<1: "Today"
            case 1: "Yesterday"
            case 2 ..< 7: meeting.start.formatted(.dateTime.weekday(.wide))
            default: meeting.start.formatted(.dateTime.day().month(.wide))
            }
            if groups.last?.title == title {
                groups[groups.count - 1].meetings.append(meeting)
            } else {
                groups.append((title, [meeting]))
            }
        }
        return groups
    }
}

/// A meeting in the list: what it was, who was in it, and when.
private struct MeetingListRow: View {
    var meeting: MeetingRow
    var onOpen: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 14) {
                MeetingTile(meeting: meeting)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    subtitle.lineLimit(1)
                }
                Spacer(minLength: 12)
                if meeting.state == .done, !meeting.actions.isEmpty {
                    let open = meeting.actions.filter { !$0.isReminded }.count
                    if open > 0 {
                        Text(open == 1 ? "1 to do" : "\(open) to do")
                            .font(Theme.detail)
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                    }
                }
                Text(meeting.time).font(Theme.detail).foregroundStyle(Theme.faint)
                    .frame(width: 64, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .frame(height: 58)
            .background(hovered ? WindowStyle.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    @ViewBuilder private var subtitle: some View {
        switch meeting.state {
        case .recording:
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text("Recording now · \(MeetingRow.minutes(from: meeting.start, to: context.date))")
                    .font(WindowStyle.small).foregroundStyle(Theme.accent)
            }
        case .writing:
            Text("Writing notes…").font(WindowStyle.small).foregroundStyle(Theme.accent.opacity(0.85))
        case .failed:
            Text(([meeting.app ?? Recording.inPerson, meeting.duration, "Notes couldn't be written"]).joined(separator: " · "))
                .font(WindowStyle.small)
                .foregroundStyle(Theme.muted)
        case .done:
            Text(([meeting.app ?? Recording.inPerson, meeting.duration] + (meeting.people.isEmpty ? [] : [MeetingTile.people(meeting.people)]))
                .joined(separator: " · "))
                .font(WindowStyle.small)
                .foregroundStyle(Theme.muted)
        }
    }
}

/// The square at a meeting's left: the bars while it records, otherwise what kind of meeting it was.
private struct MeetingTile: View {
    var meeting: MeetingRow

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WindowStyle.card)
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(meeting.state == .recording ? Theme.accent.opacity(0.45) : Theme.line)
            if meeting.state == .recording {
                SoundBars(level: 0.65, color: Theme.accent).scaleEffect(0.85)
            } else {
                Image(systemName: meeting.app == nil ? "person.2" : "video")
                    .font(.system(size: 12))
                    .foregroundStyle(meeting.state == .writing ? Theme.accent : Theme.muted)
            }
        }
        .frame(width: 34, height: 34)
    }

    /// "Saurabh, Priya +2".
    static func people(_ names: [String]) -> String {
        names.count <= 2 ? names.joined(separator: ", ") : names.prefix(2).joined(separator: ", ") + " +\(names.count - 2)"
    }
}

// MARK: One meeting

private struct OpenMeeting: View {
    var meeting: MeetingRow
    @Bindable var window: WindowModel
    var onBack: () -> Void
    /// The page's width, for whether the transcript fits beside the notes or goes over them.
    @State private var width: CGFloat = 0

    private var showsTranscript: Bool { window.showsTranscript }
    private var change: MeetingChange { window.meetingChangeID == meeting.id ? window.meetingChange : .idle }
    /// This meeting's notes are being changed.
    private var isWorking: Bool { change == .working }
    /// A change is going for some meeting: one at a time, so the box waits on every page.
    private var isBusy: Bool { window.meetingChange == .working }
    /// Only written notes can be changed or asked about.
    private var canChange: Bool { meeting.state == .done }

    /// A piece of the notes the last change wrote, lit for a moment.
    private func isNew(_ text: String) -> Bool { window.meetingChangeID == meeting.id && window.meetingUpdated.contains(text) }

    /// Where a piece of the notes is, to scroll to.
    private static func place(of text: String) -> String { "notes: " + text }

    /// The notes need this much beside the transcript; narrower, the transcript goes over them.
    private static let notesNeed: CGFloat = 440
    private var transcriptWidth: CGFloat { min(360, max(280, width - Self.notesNeed)) }
    private var transcriptFits: Bool { width - transcriptWidth >= Self.notesNeed }

    var body: some View {
        HStack(spacing: 0) {
            page
            if showsTranscript, transcriptFits { transcript }
        }
        .overlay(alignment: .trailing) {
            if showsTranscript, !transcriptFits { transcript.shadow(color: .black.opacity(0.7), radius: 24) }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .animation(Theme.motion, value: showsTranscript)
        // What was typed for one meeting isn't left in the box of the next.
        .onChange(of: meeting.id) { if !isBusy { window.meetingDraft = "" } }
    }

    private var transcript: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.line.opacity(0.7)).frame(width: 1)
            TranscriptPanel(meeting: meeting) { window.showsTranscript = false }
        }
        .frame(width: transcriptWidth)
        .transition(.move(edge: .trailing))
    }

    /// The notes, and under them the box to fix them or ask about the meeting, the same box as a chat's.
    private var page: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        header
                        notes
                    }
                    .frame(maxWidth: WindowStyle.column, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.top, 22)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
                    .opacity(isWorking ? 0.5 : 1)
                    .animation(Theme.motion, value: isWorking)
                    // The new notes fade in where the old were, the changed parts lit, then the light fades.
                    .animation(.smooth(duration: 0.5), value: meeting)
                    .animation(.smooth(duration: 0.8), value: window.meetingUpdated)
                }
                .scrollIndicators(.never)
                .fadesAboveBox()
                // A change below the fold is brought into view, so it's seen lighting up.
                .onChange(of: window.meetingUpdated) { _, updated in
                    guard let first = meeting.written.first(where: updated.contains) else { return }
                    withAnimation(.smooth(duration: 0.5)) { scroll.scrollTo(Self.place(of: first), anchor: .center) }
                }
            }
            status.padding(.horizontal, 48).padding(.bottom, 10)
            ChatBox(text: $window.meetingDraft,
                    placeholder: canChange ? "Fix the notes or ask about this meeting" : "The notes can be changed once they're written",
                    hint: "Changes only this meeting's notes", sendHelp: "Send (Return)", isDisabled: !canChange, isWorking: isBusy,
                    onSend: send)
                .padding(.horizontal, 48)
                .padding(.bottom, 20)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    /// What Case changed, or its answer, just above the box.
    @ViewBuilder private var status: some View {
        switch change {
        case .idle:
            EmptyView()
        case .working:
            HStack(spacing: 8) {
                StatusDot(color: Theme.accent, pulsing: true)
                Text("Updating the notes…").font(WindowStyle.small).foregroundStyle(Theme.muted)
            }
        case .changed(let said):
            Label(said, systemImage: "checkmark").font(WindowStyle.small).foregroundStyle(Theme.accent)
                .frame(maxWidth: WindowStyle.column)
        case .answered(let answer):
            HStack(alignment: .top, spacing: 10) {
                Text(answer).font(Theme.reading).lineSpacing(Theme.readingLineSpacing).foregroundStyle(Theme.readingInk)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { window.meetingChange = .idle } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
            .frame(maxWidth: WindowStyle.column)
        case .failed(let message):
            Text(message).font(WindowStyle.small).foregroundStyle(Theme.danger).lineLimit(2)
        }
    }

    private func send() {
        let text = window.meetingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canChange, !isBusy, !text.isEmpty else { return }
        window.onChangeMeeting(meeting, text)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: onBack) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text("All meetings")
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) { transcriptButton }
            .padding(.bottom, 10)
            Text(meeting.title).font(.system(size: 26, weight: .semibold)).foregroundStyle(isNew(meeting.title) ? Theme.accent : Theme.ink)
                .textSelection(.enabled)
                .id(Self.place(of: meeting.title))
            ChipRows(spacing: 8) {
                Chip(icon: "calendar", text: dayAndTime)
                if meeting.state == .recording {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        Chip(icon: "clock", text: MeetingRow.minutes(from: meeting.start, to: context.date))
                    }
                } else {
                    Chip(icon: "clock", text: meeting.duration)
                }
                Chip(icon: meeting.app == nil ? "person.2" : "video", text: meeting.app ?? Recording.inPerson)
                if !meeting.people.isEmpty { Chip(icon: "person", text: MeetingTile.people(meeting.people)) }
            }
        }
    }

    /// Shows what was said beside the notes, lit while it shows.
    private var transcriptButton: some View {
        Button { window.showsTranscript.toggle() } label: {
            Label("Transcript", systemImage: "text.alignleft")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(showsTranscript ? Theme.onAccent : Theme.ink)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(showsTranscript ? Theme.accent : WindowStyle.selected, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(meeting.transcript.isEmpty)
        .opacity(meeting.transcript.isEmpty ? 0.4 : 1)
        .help(showsTranscript ? "Hide the transcript" : "Show what was said")
    }

    private var dayAndTime: String {
        let calendar = Calendar.current
        let day = MeetingsPage.groups([meeting], now: window.now(), calendar: calendar).first?.title ?? ""
        return "\(day), \(meeting.time)"
    }

    @ViewBuilder private var notes: some View {
        switch meeting.state {
        case .recording:
            HStack(spacing: 10) {
                SoundBars(level: 0.6, color: Theme.accent)
                Text("Case is listening. The notes are written when the meeting ends.")
                    .font(Theme.reading).foregroundStyle(Theme.muted)
            }
        case .writing:
            HStack(spacing: 10) {
                StatusDot(color: Theme.accent, pulsing: true)
                Text("Writing the notes…").font(Theme.reading).foregroundStyle(Theme.muted)
            }
        case .failed:
            VStack(alignment: .leading, spacing: 14) {
                Text("Case couldn't write the notes for this meeting. The transcript is kept, so they can be written again.")
                    .font(Theme.reading).lineSpacing(Theme.readingLineSpacing).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { window.onRetryMeetingNotes(meeting.id) }
                    .buttonStyle(.primary)
            }
        case .done:
            VStack(alignment: .leading, spacing: 28) {
                if let summary = meeting.summary {
                    Text(summary)
                        .font(.system(size: 15))
                        .lineSpacing(5)
                        .foregroundStyle(Theme.readingInk)
                        .textSelection(.enabled)
                        .lit(isNew(summary))
                        .id(Self.place(of: summary))
                }
                ForEach(meeting.sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.heading).font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isNew(section.heading) ? Theme.accent : Theme.ink)
                            .id(Self.place(of: section.heading))
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(section.points.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Circle().fill(isNew(point) ? Theme.accent : Theme.faint).frame(width: 4, height: 4)
                                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                                    Text(point).font(Theme.reading).lineSpacing(Theme.readingLineSpacing)
                                        .foregroundStyle(Theme.readingInk)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .lit(isNew(point))
                                .id(Self.place(of: point))
                            }
                        }
                    }
                }
                if !meeting.actions.isEmpty { actions }
            }
        }
    }

    /// What to do after the meeting, last, like the end of a meeting. The user's own have a Remind button; what
    /// someone else said they'd do just says who.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Action items").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Text("\(meeting.actions.count)").font(Theme.detail).foregroundStyle(Theme.faint)
            }
            VStack(spacing: 0) {
                ForEach(Array(meeting.actions.enumerated()), id: \.element.id) { index, action in
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(action.text).font(Theme.reading).foregroundStyle(Theme.readingInk)
                                .fixedSize(horizontal: false, vertical: true)
                            if let when = action.when {
                                Text(when).font(WindowStyle.small).foregroundStyle(Theme.muted)
                            }
                        }
                        Spacer(minLength: 12)
                        if let owner = action.owner {
                            Text(owner).font(WindowStyle.small).foregroundStyle(Theme.muted)
                                .frame(width: RemindButton.width, alignment: .trailing)
                        } else {
                            RemindButton(isReminded: action.isReminded) { window.onRemindAction(meeting, action) }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .id(Self.place(of: action.text))
                    .background(isNew(action.text) ? Theme.accent.opacity(0.07) : .clear)
                    .overlay(alignment: .leading) {
                        if isNew(action.text) { Rectangle().fill(Theme.accent).frame(width: 2) }
                    }
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1).padding(.horizontal, 18) }
                    }
                }
            }
            .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
        }
    }
}

/// Remind, and once tapped the same button set: same size and place, lit amber, so the two read as one control.
private struct RemindButton: View {
    var isReminded: Bool
    var action: () -> Void

    static let width: CGFloat = 116

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isReminded ? "bell.fill" : "bell").font(.system(size: 11))
                Text(isReminded ? "Reminder set" : "Remind")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isReminded ? Theme.accent : Theme.ink)
            .frame(width: Self.width, height: 30)
            .background(isReminded ? Theme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(isReminded ? Theme.accent.opacity(0.35) : Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isReminded)
        .help(isReminded ? "In your reminders" : "Add to your reminders")
    }
}

extension View {
    /// A part of the notes a change just wrote: a soft amber wash behind it, with a bar at its edge, like a line
    /// About you just changed. Nothing when `isLit` is false, so it fades in and out in place.
    fileprivate func lit(_ isLit: Bool) -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.accent.opacity(isLit ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .leading) {
                Rectangle().fill(Theme.accent).frame(width: 2).padding(.vertical, 4).opacity(isLit ? 1 : 0)
            }
            .padding(.horizontal, -10)
            .padding(.vertical, -6)
    }
}

/// Chips side by side, each at its full width, going on to another row rather than being squeezed.
private struct ChipRows: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, place) in zip(subviews, arrange(subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    /// Where each goes, left to right, a new row when the next doesn't fit.
    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var places: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return places
    }
}

private struct Chip: View {
    var icon: String
    var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10.5))
            Text(text).lineLimit(1)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.line))
    }
}

/// What was said, by whom and when, beside the notes.
private struct TranscriptPanel: View {
    var meeting: MeetingRow
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Transcript").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 52)
            .padding(.bottom, 14)
            Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(meeting.transcript) { line in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(line.speaker).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(line.isYou ? Theme.accent : Theme.ink)
                                Text(line.time).font(Theme.detail).foregroundStyle(Theme.faint)
                            }
                            Text(line.text).font(.system(size: 13)).lineSpacing(3).foregroundStyle(Theme.readingInk)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(20)
            }
            .scrollIndicators(.never)
        }
        .background(WindowStyle.sidebar)
    }
}


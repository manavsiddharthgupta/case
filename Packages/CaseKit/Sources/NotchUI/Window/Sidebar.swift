import AppKit
import CaseCore
import SwiftUI

struct Sidebar: View {
    let model: NotchModel
    let window: WindowModel
    @State private var recentEdges = EdgeFade.Edges()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                CaseMark().frame(width: 18, height: 18)
                Text("Case").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Button(action: newChat) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New chat")
                .help("New chat (⌘N)")
                .keyboardShortcut("n")
            }
            .padding(.horizontal, 18)
            .padding(.top, 52)
            .padding(.bottom, 18)

            VStack(spacing: 2) {
                NavRow(icon: "bubble.left", title: "Chat", isOn: window.page == .chat) { window.page = .chat }
                NavRow(icon: "list.bullet.rectangle", title: "Notes", isOn: window.page == .notes) { window.page = .notes }
                NavRow(icon: "bell", title: "Reminders", isOn: window.page == .reminders) { window.page = .reminders }
                NavRow(icon: "waveform", title: "Meetings", isOn: window.page == .meetings) {
                    window.page = .meetings
                    window.openMeeting = nil
                }
                NavRow(icon: "sparkles", title: "Memory", isOn: window.page == .memory) {
                    window.page = .memory
                    window.showsVocabulary = false
                    window.openPerson = nil
                    window.openApp = nil
                }
                NavRow(icon: "link", title: "Connect apps", isOn: window.page == .connect) { window.page = .connect }
            }
            .padding(.horizontal, 10)

            if !window.chats.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(ChatRow.groups(window.chats, now: window.now())) { group in
                            Text(group.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.faint)
                                .padding(.horizontal, 10)
                                .padding(.top, group.id == 0 ? 0 : 18)
                                .padding(.bottom, 6)
                            ForEach(group.chats) { chat in
                                ChatRow(chat: chat,
                                        isOn: window.page == .chat && window.currentChatID == chat.id && !model.exchanges.isEmpty) {
                                    window.page = .chat
                                    window.onOpenChat(chat)
                                } onDelete: {
                                    window.onDeleteChat(chat)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, recentEdges.scrolls ? EdgeFade.inset : 0)
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: EdgeFade.Edges.self, of: EdgeFade.Edges.init) { _, edges in recentEdges = edges }
                .edgeFade(recentEdges)
                .padding(.top, 24)
            } else {
                Spacer()
            }

            if let download = window.speechModelDownload { SpeechModelLine(download: download, onRetry: window.onRetrySpeechModel) }
            ClaudeLine(status: window.claude, isAnswering: model.exchanges.last?.status == .working)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(WindowStyle.sidebar)
    }

    private func newChat() {
        window.page = .chat
        window.onNewChat()
    }
}

private struct NavRow: View {
    var icon: String
    var title: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .frame(width: 18)
                    .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                Text(title)
                    .font(WindowStyle.label)
                    .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(isOn ? WindowStyle.selected : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ChatGroup: Identifiable {
    var id: Int
    var title: String
    var chats: [ChatLog.Chat]
}

struct ChatRow: View {
    var chat: ChatLog.Chat
    var isOn: Bool
    var onOpen: () -> Void
    var onDelete: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Text(chat.title.isEmpty ? "Untitled" : chat.title)
                    .font(WindowStyle.label)
                    .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(isOn ? WindowStyle.selected : hovered ? WindowStyle.selected.opacity(0.5) : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Delete Chat", role: .destructive, action: onDelete)
        }
    }

    static func groups(_ chats: [ChatLog.Chat], now: Date, calendar: Calendar = .current) -> [ChatGroup] {
        var groups: [ChatGroup] = []
        for chat in chats {
            let title = group(chat.updated, now: now, calendar: calendar)
            if groups.last?.title == title {
                groups[groups.count - 1].chats.append(chat)
            } else if let index = groups.firstIndex(where: { $0.title == title }) {
                groups[index].chats.append(chat)
            } else {
                groups.append(ChatGroup(id: groups.count, title: title, chats: [chat]))
            }
        }
        return groups
    }

    static func group(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days < 7 { return "Previous 7 days" }
        if days < 30 { return "Previous 30 days" }
        var style = Date.FormatStyle.dateTime.month(.wide)
        style.timeZone = calendar.timeZone
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
        return date.formatted(style)
    }
}

private struct ClaudeLine: View {
    var status: ClaudeStatus
    var isAnswering: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusDot(color: color, pulsing: isAnswering || isStarting)
            VStack(alignment: .leading, spacing: 3) {
                Text("Claude Code").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                Text(detail).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(isProblem ? Theme.danger.opacity(0.85) : Theme.faint)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
        .help(help)
    }

    private var isProblem: Bool { status.state == .signedOut || status.state == .notInstalled }
    private var isStarting: Bool { status.state == .starting || status.state == .settingUp }

    private var color: Color {
        if isProblem { return Theme.danger }
        if isStarting { return Theme.muted }
        return Theme.accent
    }

    private var detail: String {
        switch status.state {
        case .signedOut: "Signed out"
        case .notInstalled: "Not installed"
        case .starting: "Starting…"
        case .settingUp: "Finishing setup"
        case .ready: status.version.map { "v\($0) · on your plan" } ?? "On your plan"
        }
    }

    private var help: String {
        switch status.state {
        case .signedOut: "Claude Code is signed out. Open Terminal, run claude, and sign in."
        case .notInstalled: "Case answers with your own Claude Code, which isn't installed."
        default: "Case answers with your own Claude Code, on your plan."
        }
    }
}

struct SpeechModelLine: View {
    var download: SpeechModelDownload
    var onRetry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(color: download.failed ? Theme.danger : Theme.accent, pulsing: !download.failed)
                .padding(.top, 7.5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Speech model").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    if download.failed {
                        Button(action: onRetry) {
                            Label("Try again", systemImage: "arrow.clockwise")
                                .labelStyle(.titleAndIcon)
                                .font(.system(size: 10.5, weight: .semibold))
                                .fixedSize()
                                .foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .background(Theme.accent, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Download the speech model again")
                    }
                }
                .frame(height: 22)
                Text(detail)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(download.failed ? Theme.danger.opacity(0.85) : Theme.faint)
                    .lineLimit(1)
                if download.failed {
                    Text("Apple's speech for now")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                        .frame(height: 13, alignment: .center)
                } else {
                    GeometryReader { geometry in
                        Capsule().fill(Theme.line)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent).frame(width: geometry.size.width * fraction)
                            }
                    }
                    .frame(height: 3)
                    .frame(height: 13)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
        .help(download.failed ? "The speech model didn't download. Case uses Apple's speech recognition until it does."
                              : "The speech model downloads once. Until it's here, Case uses Apple's speech recognition.")
    }

    private var fraction: CGFloat {
        download.total > 0 ? min(1, CGFloat(download.received) / CGFloat(download.total)) : 0
    }

    private var detail: String {
        if download.failed { return "Couldn't download" }
        return "Downloading \(download.received / 1_000_000) of \(download.total / 1_000_000) MB"
    }
}

import AppKit
import CaseCore
import SwiftUI

/// Case's window: the chat it shares with the notch, every chat before it, the notes and what Case knows about
/// the user. The notch's Darkroom look: pure black, ink text, amber only for what's live, due or being typed into.
public struct CaseWindowView: View {
    let model: NotchModel
    let window: WindowModel

    public init(model: NotchModel, window: WindowModel) {
        self.model = model
        self.window = window
    }

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, window: window)
                .frame(width: 236)
            Rectangle().fill(Theme.line.opacity(0.7)).frame(width: 1)
            Group {
                switch window.page {
                case .chat: ChatPage(model: model, window: window)
                case .notes: NotesPage(window: window)
                case .reminders: RemindersPage(window: window)
                case .meetings: MeetingsPage(window: window)
                case .aboutYou: AboutYouPage(window: window)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
        }
        .frame(minWidth: 860, minHeight: 560)
        .background(Theme.surface)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .background(KeyWatcher { window.isKey = $0 })
        .onChange(of: window.page, initial: true) { _, page in window.onShow(page) }
        .onChange(of: window.isKey) { _, isKey in if isKey { window.onShow(window.page) } }
    }
}

enum WindowStyle {
    /// Room for a note's time, "12:10 AM" with a 12-hour clock.
    static let timeColumn: CGFloat = 70
    static let sidebar = Color(hex: 0x0A0A0A)
    static let card = Color(hex: 0x111111)
    static let selected = Color(hex: 0x1A1A1A)
    static let composer = Color(hex: 0x0E0E0E)
    static let pageTitle = Font.system(size: 22, weight: .semibold)
    /// How tall the fade above the box to type in is: about three lines.
    static let chatFade: CGFloat = 88
    /// Every page's header, down to the bottom of its second line.
    static let headerHeight: CGFloat = 108
    static let label = Font.system(size: 13)
    static let small = Font.system(size: 12)
    /// How wide the reading column gets, however wide the window.
    static let column: CGFloat = 680
}

/// Tells whether the window holding it has the keyboard.
private struct KeyWatcher: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = Watching()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? Watching)?.onChange = onChange
    }

    final class Watching: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onChange(window.isKeyWindow) }
                })
            }
            onChange(window.isKeyWindow)
        }
    }
}

// MARK: Sidebar

private struct Sidebar: View {
    let model: NotchModel
    let window: WindowModel
    /// Which ends of Recent have more chats past them, to fade there.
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
                .help("New chat (⌘N)")
                .keyboardShortcut("n")
            }
            .padding(.horizontal, 18)
            // Room for the window's own buttons above.
            .padding(.top, 52)
            .padding(.bottom, 18)

            VStack(spacing: 2) {
                NavRow(icon: "bubble.left", title: "Chat", isOn: window.page == .chat) { window.page = .chat }
                NavRow(icon: "book.closed", title: "Notes", isOn: window.page == .notes) {
                    window.page = .notes
                    window.openNoteDay = nil
                }
                NavRow(icon: "bell", title: "Reminders", isOn: window.page == .reminders) { window.page = .reminders }
                NavRow(icon: "waveform", title: "Meetings", isOn: window.page == .meetings) {
                    window.page = .meetings
                    window.openMeeting = nil
                }
                NavRow(icon: "person", title: "About you", isOn: window.page == .aboutYou) { window.page = .aboutYou }
            }
            .padding(.horizontal, 10)

            if !window.chats.isEmpty {
                Text("RECENT")
                    .font(Theme.detail)
                    .tracking(Theme.detailTracking * 2)
                    .foregroundStyle(Theme.faint)
                    .padding(.horizontal, 20)
                    .padding(.top, 28)
                    .padding(.bottom, 8)
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(window.chats) { chat in
                            ChatRow(chat: chat, now: window.now(),
                                    isOn: window.page == .chat && window.currentChatID == chat.id && !model.exchanges.isEmpty) {
                                window.page = .chat
                                window.onOpenChat(chat)
                            } onDelete: {
                                window.onDeleteChat(chat)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, recentEdges.scrolls ? EdgeFade.inset : 0)
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: EdgeFade.Edges.self, of: EdgeFade.Edges.init) { _, edges in recentEdges = edges }
                .edgeFade(recentEdges)
            } else {
                Spacer()
            }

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
    var soon = false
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
                    .foregroundStyle(isOn ? Theme.ink : soon ? Theme.faint : Theme.muted)
                Spacer()
                if soon {
                    Text("Soon")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.faint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(Theme.line))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(isOn ? WindowStyle.selected : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(soon)
        .opacity(soon ? 0.7 : 1)
    }
}

struct ChatRow: View {
    var chat: ChatLog.Chat
    var now: Date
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
                Text(Self.when(chat.updated, now: now))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.faint)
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

    /// "now", "5m", "3h", "Yday", a weekday this week, then the date.
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600))h" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yday" }
        if seconds < 6 * 86400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// Claude Code at the foot of the sidebar: an amber dot while it's connected, pulsing while it answers, red when
/// it's signed out or missing, and gray while Case is still starting it.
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

// MARK: Chat

private struct ChatPage: View {
    let model: NotchModel
    let window: WindowModel

    var body: some View {
        if model.exchanges.isEmpty || model.isOnboarding {
            HomeScreen(model: model, window: window)
        } else {
            VStack(spacing: 0) {
                TopBar(model: model, window: window)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 34) {
                        ForEach(model.exchanges) { exchange in
                            TurnView(exchange: exchange, model: model)
                        }
                    }
                    .frame(maxWidth: WindowStyle.column, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.top, 28)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .fadesAboveBox()
                Composer(model: model, window: window, placeholder: "Ask a follow-up")
                    .padding(.horizontal, 48)
                    .padding(.bottom, 20)
                    .padding(.top, 8)
            }
        }
    }
}

private struct TopBar: View {
    let model: NotchModel
    let window: WindowModel

    var body: some View {
        PageHeader(title: ChatLog.title(model.exchanges.first?.question ?? ""), detail: started) {
            Menu {
                Button("New Chat") { window.onNewChat() }
                if let current {
                    Divider()
                    Button("Delete Chat", role: .destructive) { window.onDeleteChat(current) }
                }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    /// "Started 3 Dec at 1:58 AM"
    private var started: String {
        let when = FriendlyDate.day(current?.started ?? window.now(), now: window.now(), calendar: .current)
        let relative = ["Today", "Yesterday"].contains { when.hasPrefix($0) }
        return "Started " + (relative ? when.prefix(1).lowercased() + when.dropFirst() : when)
    }

    private var current: ChatLog.Chat? {
        window.chats.first { $0.id == window.currentChatID }
    }
}

/// A question and its answer, laid out like the notch: the question a step quieter beside a dot, the answer under it.
private struct TurnView: View {
    let exchange: Exchange
    let model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: exchange.status == .working ? Theme.accent : Theme.muted, pulsing: exchange.status == .working)
                Text(exchange.question)
                    .font(Theme.reading)
                    .tracking(Theme.readingTracking)
                    .foregroundStyle(Theme.questionInk)
                    .textSelection(.enabled)
            }
            AnswerView(exchange: exchange, lookUpFile: model.lookUpFile, onOpenFile: model.onOpenFile)
                .textSelection(.enabled)
                .padding(.leading, Theme.dot + 10)
        }
    }
}

/// The box to ask in, two rows tall: the words on top, and below them how to talk and the button that sends, or
/// stops an answer being written. A thin amber light on its top edge shows it's ready to type into.
private struct Composer: View {
    let model: NotchModel
    @Bindable var window: WindowModel
    var placeholder: String

    private var isWorking: Bool { model.exchanges.last?.status == .working }

    var body: some View {
        ChatBox(text: $window.draft, placeholder: model.isOnboarding ? "Case is getting to know you in the notch…" : placeholder,
                hint: "Return to ask · ⇧ Return for a new line", sendHelp: "Ask (Return)", isDisabled: model.isOnboarding,
                isWorking: isWorking, showsTalk: true, onStop: window.onStop, onSend: send)
    }

    private func send() {
        let text = window.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking, !model.isOnboarding else { return }
        window.draft = ""
        window.onAsk(text)
    }
}

/// A page that scrolls above the box to type in: with more of it below, its last lines fade out above the box
/// instead of being cut, more as more is scrolled past.
private struct FadeAboveBox: ViewModifier {
    @State private var below: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { scroll in
                let past = scroll.contentSize.height - scroll.contentOffset.y - scroll.containerSize.height
                return past > 1 ? min(past / WindowStyle.chatFade, 1) : 0
            } action: { _, past in below = past }
            .edgeFade(EdgeFade.Edges(bottom: below), length: WindowStyle.chatFade)
    }
}

extension View {
    fileprivate func fadesAboveBox() -> some View { modifier(FadeAboveBox()) }
}

/// The box to type to Case in, the same wherever it is: a chat, or telling Case what to change about you.
struct ChatBox: View {
    @Binding var text: String
    var placeholder: String
    /// The line under the box.
    var hint: String
    var sendHelp: String
    var isDisabled = false
    /// Case is busy with what was sent: the button stops it when there's a way to, and the box waits otherwise.
    var isWorking = false
    var showsTalk = false
    var onStop: (() -> Void)?
    var onSend: () -> Void
    @FocusState private var focused: Bool

    private var canSend: Bool { !isWorking && !isDisabled && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var stops: Bool { isWorking && onStop != nil }

    var body: some View {
        VStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(placeholder, text: $text, axis: .vertical)
                    .disabled(isDisabled || (isWorking && onStop == nil))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .tracking(Theme.readingTracking)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2...8)
                    .focused($focused)
                    .onSubmit { if canSend { onSend() } }
                    // Return sends; Shift-Return starts a new line, where the cursor is.
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                        return .handled
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 15)

                HStack(spacing: 8) {
                    Spacer()
                    if showsTalk {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform").font(.system(size: 11, weight: .medium))
                            Text("Hold")
                            Kbd("⌥⌘")
                            Text("to talk")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.faint)
                        .padding(.trailing, 4)
                    }
                    Button { stops ? onStop?() : onSend() } label: {
                        Image(systemName: stops ? "stop.fill" : "arrow.up")
                            .font(.system(size: stops ? 10 : 13, weight: .bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 30, height: 30)
                            .background(Theme.accent.opacity(stops || canSend ? 1 : 0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!stops && !canSend)
                    .help(stops ? "Stop" : sendHelp)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .background(WindowStyle.composer, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line))
            .overlay(alignment: .top) {
                // The safelight: brightest in the middle of the top edge, gone by the corners.
                LinearGradient(colors: [.clear, Theme.accent.opacity(focused ? 0.9 : 0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1)
                    .padding(.horizontal, 60)
            }
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.accent.opacity(focused ? 0.07 : 0.03))
                    .blur(radius: 18)
                    .offset(y: -6)
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            Text(hint)
                .font(Theme.detail)
                .foregroundStyle(Theme.faint)
                .lineLimit(1)
        }
        .frame(maxWidth: WindowStyle.column)
        .onAppear { focused = true }
    }
}

/// A fresh chat: a greeting and the box to ask in, in the middle until the first question.
private struct HomeScreen: View {
    let model: NotchModel
    let window: WindowModel

    var body: some View {
        ZStack(alignment: .top) {
            // A faint warm light from above, like a darkroom's safelight.
            RadialGradient(colors: [Theme.accent.opacity(0.13), .clear], center: .top, startRadius: 0, endRadius: 420)
                .frame(height: 420)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    Text(greeting)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(window.now().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
                Composer(model: model, window: window, placeholder: "Ask Case, or tell it what to do…")
                    .padding(.top, 30)
                // Onboarding takes every answer in the notch, so there's nothing to suggest yet. When three
                // don't fit in a row, the last goes.
                IdeaRow(spacing: 8) {
                    ForEach(model.isOnboarding ? [] : window.ideas, id: \.self) { idea in
                        Button { window.onAsk(idea) } label: {
                            Text(idea)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .overlay(Capsule().strokeBorder(Theme.line))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: WindowStyle.column, minHeight: 28)
                .animation(.easeOut(duration: 0.25), value: window.ideas)
                .padding(.top, 24)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 48)
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: window.now())
        let part = hour < 5 ? "Good evening" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return window.name.isEmpty ? part : "\(part), \(window.name)"
    }
}

/// The questions under a new chat's box, in one centred row: each at its full width, and the ones that don't fit
/// left out from the end, never squeezed.
private struct IdeaRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = fitting(subviews, in: proposal.width)
        let width = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = fitting(subviews, in: bounds.width)
        let width = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        var x = bounds.midX - width / 2
        for (index, subview) in subviews.enumerated() {
            guard index < sizes.count else {
                // Left out: placed far off the window, where it's never seen.
                subview.place(at: CGPoint(x: -10_000, y: -10_000), anchor: .center, proposal: .unspecified)
                continue
            }
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
            x += sizes[index].width + spacing
        }
    }

    /// The sizes of the ones that fit, from the first.
    private func fitting(_ subviews: Subviews, in width: CGFloat?) -> [CGSize] {
        var sizes: [CGSize] = []
        var used: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let next = used + (sizes.isEmpty ? 0 : spacing) + size.width
            if let width, next > width { break }
            sizes.append(size)
            used = next
        }
        return sizes
    }
}

// MARK: Pages

/// The top of every page: a title and a line under it, always the same height, so the line below sits in the same
/// place on every page. A page opened from another has the way back above its title.
struct PageHeader<Trailing: View>: View {
    var title: String
    var detail: String
    var back: (label: String, action: () -> Void)?
    @ViewBuilder var trailing: Trailing

    init(title: String, detail: String, back: (label: String, action: () -> Void)? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.back = back
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(WindowStyle.pageTitle).foregroundStyle(Theme.ink).lineLimit(1)
                Text(detail).font(WindowStyle.label).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 16)
            trailing
        }
        .frame(maxWidth: WindowStyle.column + 40)
        .frame(height: WindowStyle.headerHeight, alignment: .bottom)
        .overlay(alignment: .topLeading) {
            if let back {
                Button(action: back.action) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text(back.label)
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 22)
                // Esc goes back, as does ⌘[.
                .keyboardShortcut(.cancelAction)
                .background(Button("", action: back.action).keyboardShortcut("[", modifiers: .command).hidden())
                .help("Back to \(back.label.lowercased()) (Esc)")
            }
        }
        .padding(.horizontal, 48)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
    }
}

struct NotesPage: View {
    @Bindable var window: WindowModel
    @State private var search = ""

    var body: some View {
        if let id = window.openNoteDay, let day = window.notes.first(where: { $0.id == id }) {
            OpenDay(day: day) { window.openNoteDay = nil }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Notes", detail: "Everything Case saved, day by day") {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.faint)
                    TextField("Search notes", text: $search)
                        .textFieldStyle(.plain)
                        .font(WindowStyle.label)
                        .foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 12)
                .frame(width: 240, height: 32)
                .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
            }
            let days = shown
            if days.isEmpty {
                Spacer()
                Text(search.isEmpty ? "Nothing saved yet. Case notes bills, tickets and papers from Downloads, and anything you ask it to remember."
                     : "No notes match “\(search)”.")
                    .font(WindowStyle.label)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        ForEach(NotePreview.groups(days, now: window.now(), calendar: .current), id: \.title) { group in
                            VStack(alignment: .leading, spacing: 12) {
                                Text(group.title.uppercased())
                                    .font(Theme.detail)
                                    .tracking(Theme.detailTracking * 2)
                                    .foregroundStyle(Theme.faint)
                                ForEach(group.days) { day in
                                    DayCard(day: day, total: window.notes.first { $0.id == day.id }?.notes.count ?? day.notes.count,
                                            isSearching: !search.trimmingCharacters(in: .whitespaces).isEmpty) {
                                        window.openNoteDay = day.id
                                    }
                                }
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

    private var shown: [NoteDay] { Self.matching(window.notes, search) }

    /// The days with a note or summary that has every word searched for, in any case, accents or not.
    static func matching(_ notes: [NoteDay], _ search: String) -> [NoteDay] {
        func folded(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = folded(search).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return notes }
        func matches(_ text: String) -> Bool { words.allSatisfy(folded(text).contains) }
        return notes.compactMap { day in
            var day = day
            day.notes = day.notes.filter { matches([$0.text, $0.tag, $0.from].compactMap(\.self).joined(separator: " ")) }
            if let summary = day.summary, !matches(summary) { day.summary = nil }
            return day.notes.isEmpty && day.summary == nil ? nil : day
        }
    }
}

/// A day on the Notes page before it's opened: enough to know what's in it, not all of it.
private struct DayCard: View {
    var day: NoteDay
    /// Notes the whole day has, to say how many matched a search.
    var total: Int
    var isSearching: Bool
    var onOpen: () -> Void
    @State private var hovered = false

    private var isToday: Bool { day.title == "Today" }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let summary = day.summary {
                    Text(summary)
                        .font(Theme.reading)
                        .lineSpacing(Theme.readingLineSpacing)
                        .foregroundStyle(Theme.readingInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if !day.notes.isEmpty { notes }
                footer
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? WindowStyle.selected : WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hovered ? Theme.accent.opacity(0.35) : Theme.line.opacity(0.8)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.smooth(duration: 0.18), value: hovered)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if isToday { StatusDot(color: Theme.accent).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 } }
            Text(day.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
            if day.title != day.date { Text(day.date).font(Theme.detail).foregroundStyle(Theme.faint) }
            Spacer(minLength: 8)
            Text(count).font(Theme.detail).foregroundStyle(isSearching ? Theme.accent.opacity(0.85) : Theme.muted)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovered ? Theme.ink : Theme.faint)
                .offset(x: hovered ? 2 : 0)
        }
    }

    private var count: String {
        let notes = day.notes.count
        if isSearching { return "\(notes) of \(total) match" }
        return notes == 1 ? "1 note" : "\(notes) notes"
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(NotePreview.lead(day)) { note in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(note.time).font(Theme.detail).foregroundStyle(Theme.faint).lineLimit(1).fixedSize()
                        .frame(width: WindowStyle.timeColumn, alignment: .leading)
                    Text(note.text).font(.system(size: 13.5)).foregroundStyle(day.summary == nil ? Theme.readingInk : Theme.muted)
                        .lineLimit(1)
                }
            }
            if NotePreview.more(day) > 0 {
                Text("+\(NotePreview.more(day)) more").font(Theme.detail).foregroundStyle(Theme.faint).padding(.leading, WindowStyle.timeColumn + 14)
            }
        }
        .padding(.top, day.summary == nil ? 0 : 2)
    }

    private func records(_ kinds: [NotePreview.Kind]) -> Text {
        kinds.enumerated().reduce(Text("")) { line, item in
            let (index, kind) = item
            var part = line + Text(index == 0 ? "" : "  ·  ").foregroundStyle(Theme.faint)
                + Text(kind.counted).foregroundStyle(Theme.muted)
            if let total = kind.total { part = part + Text("  " + total).foregroundStyle(Theme.accent).fontWeight(.medium) }
            return part
        }
        .font(.system(size: 12.5))
    }

    /// "2 bills ₹967 · 1 ticket", with where the notes came from on the right.
    @ViewBuilder private var footer: some View {
        let kinds = NotePreview.kinds(day)
        let sources = NotePreview.sources(day)
        if !kinds.isEmpty || !sources.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !kinds.isEmpty { records(kinds).lineLimit(1) }
                Spacer(minLength: 8)
                if !sources.isEmpty {
                    Text(sources.prefix(3).joined(separator: " · ")).font(Theme.detail).foregroundStyle(Theme.faint).lineLimit(1)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// One day, opened from its card: every note, as the page showed them before cards, with the way back on top.
/// One day, opened from its card: every note, as the page showed them before cards, with the way back on top.
private struct OpenDay: View {
    var day: NoteDay
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: day.title, detail: detail, back: ("All notes", onBack)) { EmptyView() }
            ScrollView {
                DayView(day: day, titled: false)
                    .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var detail: String {
        let count = day.notes.count == 1 ? "1 note" : "\(day.notes.count) notes"
        return (day.title == day.date ? "" : day.date + " · ") + count
    }
}

private struct DayView: View {
    var day: NoteDay
    /// Opened on its own, the day's name is the page's title instead.
    var titled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if titled {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(day.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    if day.title != day.date { Text(day.date).font(Theme.detail).foregroundStyle(Theme.faint) }
                }
            }
            if let summary = day.summary {
                HStack(alignment: .top, spacing: 12) {
                    Rectangle().fill(Theme.accent.opacity(0.8)).frame(width: 2)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("END OF DAY").font(Theme.detail).tracking(Theme.detailTracking * 2).foregroundStyle(Theme.accent.opacity(0.85))
                        Text(summary).font(Theme.reading).lineSpacing(Theme.readingLineSpacing).foregroundStyle(Theme.readingInk)
                            .textSelection(.enabled)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            }
            VStack(spacing: 0) {
                ForEach(day.notes) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(note.time).font(Theme.detail).foregroundStyle(Theme.faint).lineLimit(1).fixedSize()
                        .frame(width: WindowStyle.timeColumn, alignment: .leading)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note.text).font(Theme.reading).tracking(Theme.readingTracking).foregroundStyle(Theme.readingInk)
                                .textSelection(.enabled)
                            if note.tag != nil || note.from != nil {
                                HStack(spacing: 8) {
                                    if let tag = note.tag { Tag(text: tag, amount: note.amount) }
                                    if let from = note.from { Text("from \(from)").font(Theme.detail).foregroundStyle(Theme.faint) }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.5)).frame(height: 1) }
                }
            }
        }
    }
}

private struct Tag: View {
    var text: String
    var amount: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(text.uppercased()).tracking(Theme.detailTracking)
            if let amount { Text(amount).foregroundStyle(Theme.ink) }
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Everything Case will remind the user of: the smart reminders that wait for something on the Mac, and the
/// Reminders app's, which go off at a time.
private struct RemindersPage: View {
    let window: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Reminders", detail: "What Case will remind you of. Ask Case to add one.") { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    section("Smart reminders", "Go off when something happens on your Mac",
                            empty: "Nothing yet. Say “remind me when I open Chrome” to Case.",
                            isEmpty: window.smartReminders.isEmpty) {
                        ForEach(window.smartReminders) { row in
                            SmartReminderRow(row: row) { window.onDeleteSmartReminder(row) }
                        }
                    }
                    section("Reminders", "From the Reminders app, at a time",
                            empty: "Nothing to do. Say “remind me to call Rahul at 6” to Case.",
                            isEmpty: window.reminders.isEmpty) {
                        ForEach(window.reminders) { row in
                            ReminderRowView(row: row) { window.onCompleteReminder(row) }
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

    private func section(_ title: String, _ detail: String, empty: String, isEmpty: Bool,
                         @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.detail).foregroundStyle(Theme.faint)
            }
            if isEmpty {
                Text(empty).font(WindowStyle.label).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // The rows' own padding lines their text up with the heading, and lights them on hover.
                VStack(spacing: 0) { rows() }
                    .padding(.horizontal, -16)
            }
        }
    }
}

private struct SmartReminderRow: View {
    var row: SmartRow
    var onDelete: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
                .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(row.text).font(Theme.reading).tracking(Theme.readingTracking).foregroundStyle(Theme.readingInk)
                HStack(spacing: 8) {
                    Text(row.when).font(Theme.detail).foregroundStyle(Theme.muted)
                    if let state = row.state { Text("· " + state).font(Theme.detail).foregroundStyle(Theme.accent.opacity(0.85)) }
                }
            }
            Spacer(minLength: 8)
            Button(action: onDelete) {
                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.faint).frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .opacity(hovered ? 1 : 0)
            .help("Delete this reminder")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .rowDivider()
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu { Button("Delete Reminder", role: .destructive, action: onDelete) }
    }

    private var icon: String {
        switch row.kind {
        case .app: "macwindow"
        case .file: "arrow.down.doc"
        case .reply: "bubble.left"
        }
    }
}

private struct ReminderRowView: View {
    var row: ReminderRow
    var onDone: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button(action: onDone) {
                Image(systemName: hovered ? "checkmark.circle" : "circle")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(hovered ? Theme.accent : Theme.muted)
            }
            .buttonStyle(.plain)
            .help("Mark as done")
            Text(row.title).font(Theme.reading).tracking(Theme.readingTracking).foregroundStyle(Theme.readingInk)
            Spacer(minLength: 8)
            if row.isRepeating {
                Image(systemName: "repeat").font(.system(size: 10)).foregroundStyle(Theme.faint)
            }
            if let due = row.due {
                Text(due).font(Theme.detail).foregroundStyle(row.isLate ? Theme.danger : Theme.muted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .rowDivider()
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

extension View {
    /// A hairline under a row in a card.
    fileprivate func rowDivider() -> some View {
        overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1).padding(.leading, 16) }
    }
}

/// What Case always knows about the user, a line each. Nothing is edited here by hand: the user tells Case what
/// to change, Case rewrites the list, and the lines it changed glow for a moment.
private struct AboutYouPage: View {
    @Bindable var window: WindowModel

    private var isWorking: Bool { window.aboutYouState == .working }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "About you", detail: "What Case always knows. It learned this when you met; tell it what to change.") { EmptyView() }
            ScrollView {
                Group {
                    if window.aboutYou.isEmpty {
                        Text("Nothing yet. Case learns about you in a short chat after setup, or tell it about yourself below.")
                            .font(WindowStyle.label)
                            .foregroundStyle(Theme.muted)
                    } else {
                        lines
                    }
                }
                .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
            .fadesAboveBox()
            // The box to tell Case in is the chat's, where the chat has it.
            status.padding(.bottom, 10)
            ChatBox(text: $window.aboutYouDraft,
                    placeholder: window.aboutYou.isEmpty ? "Tell Case about yourself, like “I'm Manav, a lead engineer in Bengaluru”"
                        : "Tell Case what to change, like “Saurabh is a colleague, not a friend”",
                    hint: "Kept on this Mac · Changes count from your next chat", sendHelp: "Change it (Return)",
                    isWorking: isWorking, onSend: send)
                .padding(.horizontal, 48)
                .padding(.bottom, 20)
                .padding(.top, 8)
        }
    }

    private var lines: some View {
        VStack(spacing: 0) {
            ForEach(Array(window.aboutYou.enumerated()), id: \.offset) { index, line in
                AboutYouLine(line: line, isNew: window.aboutYouUpdated.contains(line), isLast: index == window.aboutYou.count - 1)
            }
        }
        .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
        .opacity(isWorking ? 0.5 : 1)
        .animation(Theme.motion, value: isWorking)
        .animation(.smooth(duration: 0.6), value: window.aboutYouUpdated)
        .textSelection(.enabled)
    }

    /// How the last change went, just above the box, while there's something to say.
    @ViewBuilder private var status: some View {
        switch window.aboutYouState {
        case .idle:
            EmptyView()
        case .working:
            HStack(spacing: 8) {
                StatusDot(color: Theme.accent, pulsing: true)
                Text("Updating what Case knows…").font(WindowStyle.small).foregroundStyle(Theme.muted)
            }
        case .updated:
            Label("Updated", systemImage: "checkmark").font(WindowStyle.small).foregroundStyle(Theme.accent)
        case .unchanged:
            Text("Nothing needed changing.").font(WindowStyle.small).foregroundStyle(Theme.muted)
        case .failed(let message):
            Text(message).font(WindowStyle.small).foregroundStyle(Theme.danger).lineLimit(2)
        }
    }

    private func send() {
        let text = window.aboutYouDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isWorking, !text.isEmpty else { return }
        window.onChangeAboutYou(text)
    }
}

/// One thing Case knows, with a small sign of what it's about. A line Case just changed glows amber.
private struct AboutYouLine: View {
    var line: String
    var isNew: Bool
    var isLast: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: Self.icon(for: line))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isNew ? Theme.accent : Theme.faint)
                .frame(width: 18)
            text
                .font(Theme.reading)
                .tracking(Theme.readingTracking)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isNew {
                Text("UPDATED")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .tracking(Theme.detailTracking * 2)
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(isNew ? Theme.accent.opacity(0.07) : .clear)
        .overlay(alignment: .leading) {
            if isNew { Rectangle().fill(Theme.accent).frame(width: 2) }
        }
        .overlay(alignment: .bottom) {
            if !isLast { Rectangle().fill(Theme.line.opacity(0.5)).frame(height: 1).padding(.leading, 50) }
        }
    }

    /// "Work: lead engineer" with "Work:" a step quieter, so the eye lands on what's known.
    private var text: Text {
        guard let colon = line.firstIndex(of: ":"), line.distance(from: line.startIndex, to: colon) <= 24,
              line[line.index(after: colon)...].hasPrefix(" ") else {
            return Text(line).foregroundStyle(Theme.readingInk)
        }
        return Text(line[...colon]).foregroundStyle(Theme.muted) + Text(line[line.index(after: colon)...]).foregroundStyle(Theme.ink)
    }

    static func icon(for line: String) -> String {
        let start = line.lowercased().prefix(40)
        let signs: [(words: [String], icon: String)] = [
            (["name", "call me", "goes by"], "person"),
            (["language", "hindi", "english"], "character.bubble"),
            (["work", "job", "role", "engineer", "company"], "briefcase"),
            (["project"], "folder"),
            (["people", "family", "friend", "colleague", "sister", "brother", "dad", "mom"], "person.2"),
            (["email", "gmail", "outlook"], "envelope"),
            (["calendar"], "calendar"),
            (["whatsapp", "chat", "message", "slack", "telegram"], "bubble.left.and.bubble.right"),
            (["live", "home", "city", "from "], "house"),
        ]
        return signs.first { sign in sign.words.contains(where: start.contains) }?.icon ?? "sparkle"
    }
}


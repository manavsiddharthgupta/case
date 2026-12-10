import SwiftUI

struct MemoryPage: View {
    @Bindable var window: WindowModel
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Memory", detail: "What Case remembers about you. It reads this before every chat.") {
                if window.memoryTab == .people && !window.people.isEmpty {
                    SearchField(prompt: "Search people", text: $search)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    MemoryTabs(on: $window.memoryTab)
                    Group {
                        switch window.memoryTab {
                        case .you: YouTab(window: window)
                        case .people: PeopleTab(window: window, search: search)
                        case .apps: AppsTab(window: window)
                        }
                    }
                    .opacity(window.memoryState == .working ? 0.5 : 1)
                    .animation(Theme.motion, value: window.memoryState == .working)
                    .animation(Theme.motion, value: window.removing)
                }
                .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .fadesAboveBox()
            MemoryBox(window: window, edit: edit, placeholder: placeholder)
        }
        .background {
            if window.openPerson != nil || window.openApp != nil {
                Button("Close") {
                    window.openPerson = nil
                    window.openApp = nil
                }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
            }
        }
        .onChange(of: window.memoryTab) {
            window.openPerson = nil
            window.openApp = nil
            search = ""
            guard window.memoryState != .working else { return }
            window.memoryDraft = ""
            window.memoryState = .idle
        }
    }

    private var edit: MemoryEdit {
        switch window.memoryTab {
        case .you: .you
        case .people: .people
        case .apps: .apps
        }
    }

    static func people(_ people: [PersonRow], matching search: String) -> [PersonRow] {
        let words = SearchWords(search)
        guard !words.isEmpty else { return people }
        return people.filter { words.match([$0.name, $0.note]) }
    }

    private var placeholder: String {
        switch window.memoryTab {
        case .you:
            window.aboutYou.isEmpty ? "Tell Case about yourself, like “I'm Manav, a lead engineer in Bengaluru”"
                : "Tell Case something to remember or change"
        case .people:
            "Tell Case about anyone: add, change or forget, like “Rahul is my cousin”"
        case .apps:
            "Tell Case how you use any app, like “In Chrome, my work profile is for GitHub”"
        }
    }
}

private struct MemoryTabs: View {
    @Binding var on: MemoryTab

    var body: some View {
        HStack(spacing: 22) {
            tab("You", .you)
            tab("People", .people)
            tab("Apps", .apps)
            Spacer(minLength: 0)
        }
        .tabsLine()
    }

    private func tab(_ title: String, _ tab: MemoryTab) -> some View {
        Button { on = tab } label: { TabLabel(title: title, isOn: on == tab) }.buttonStyle(.plain)
    }
}

private struct MemoryBox: View {
    @Bindable var window: WindowModel
    var edit: MemoryEdit
    var placeholder: String

    private var isWorking: Bool { window.memoryState == .working }

    var body: some View {
        VStack(spacing: 0) {
            status.padding(.horizontal, 48).padding(.bottom, 10)
            ChatBox(text: $window.memoryDraft, placeholder: placeholder,
                    hint: "Kept on this Mac · Case also learns from what you say in chats", sendHelp: "Change it (Return)",
                    isWorking: isWorking, onSend: send)
                .padding(.horizontal, 48)
                .padding(.bottom, 20)
                .padding(.top, 8)
        }
    }

    @ViewBuilder private var status: some View {
        switch window.memoryState {
        case .idle:
            EmptyView()
        case .working:
            HStack(spacing: 8) {
                StatusDot(color: Theme.accent, pulsing: true)
                Text("Updating Case's memory…").font(WindowStyle.small).foregroundStyle(Theme.muted)
            }
        case .updated:
            Label("Done · Case uses it from your next chat", systemImage: "checkmark").font(WindowStyle.small).foregroundStyle(Theme.muted)
        case .unchanged:
            Text("Nothing needed changing.").font(WindowStyle.small).foregroundStyle(Theme.muted)
        case .asking(let question):
            Text(question).font(WindowStyle.small).foregroundStyle(Theme.ink).lineLimit(2)
        case .failed(let message):
            Text(message).font(WindowStyle.small).foregroundStyle(Theme.danger).lineLimit(2)
        }
    }

    private func send() {
        let text = window.memoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isWorking, !text.isEmpty else { return }
        window.onChangeMemory(edit, text)
    }
}

// MARK: Pieces

private struct KnownLine: View {
    var line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line)
                .font(.system(size: 14))
                .foregroundStyle(Theme.readingInk)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
    }
}

private struct OpenRow<Content: View>: View {
    var isOpen: Bool
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(isOpen ? WindowStyle.card : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, -14)
    }
}

// MARK: You

private struct YouTab: View {
    @Bindable var window: WindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if window.aboutYou.isEmpty {
                Text("Nothing yet. Case learns about you in a short chat after setup and as you talk, or tell it about yourself below.")
                    .font(WindowStyle.label)
                    .foregroundStyle(Theme.muted)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(window.aboutYou.enumerated()), id: \.offset) { _, line in
                        KnownLine(line: line)
                    }
                }
            }
            Button { window.showsVocabulary = true } label: {
                HStack(spacing: 6) {
                    Text("Vocabulary").foregroundStyle(Theme.ink)
                    Text(window.vocabulary.isEmpty ? "Names and words Case should spell right"
                         : "\(window.vocabulary.count) \(window.vocabulary.count == 1 ? "word" : "words") Case spells right when you talk")
                        .foregroundStyle(Theme.faint)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                .font(.system(size: 13))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: People

private struct PeopleTab: View {
    @Bindable var window: WindowModel
    var search: String

    private var shown: [PersonRow] { MemoryPage.people(window.people, matching: search) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if window.people.isEmpty {
                Text("Nobody yet. Case learns who people are as you talk about them, or tell it below.")
                    .font(WindowStyle.label).foregroundStyle(Theme.muted)
            } else if shown.isEmpty {
                Text("Nobody matches “\(search)”.").font(WindowStyle.label).foregroundStyle(Theme.muted)
            } else {
                ForEach(shown) { person in
                    if window.removing[.person(person.id)] != nil {
                        RemovedLine(text: "Forgot \(person.name)") { window.undo(.person(person.id)) }
                    } else {
                        MemoryRow(title: person.name, note: person.note, isOpen: window.openPerson == person.id,
                                  trashHelp: "Forget \(person.name)", onOpen: { open(person) }, onTrash: { window.forget(person.id) })
                    }
                }
            }
        }
    }

    private func open(_ person: PersonRow) {
        window.openPerson = window.openPerson == person.id ? nil : person.id
        if window.memoryState != .working { window.memoryState = .idle }
    }
}

private struct MemoryRow: View {
    var title: String
    var note: String
    var empty = "Nothing yet"
    var isOpen: Bool
    var trashHelp: String
    var onOpen: () -> Void
    var onTrash: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        OpenRow(isOpen: isOpen) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                        Text(note.isEmpty ? empty : note)
                            .font(.system(size: 13))
                            .foregroundStyle(isOpen && !note.isEmpty ? Theme.readingInk : Theme.faint)
                            .lineLimit(isOpen ? nil : 1)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                trash
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovered ? Theme.ink : Theme.faint)
                    .frame(width: 12)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    private var trash: some View {
        let shown = onTrash != nil && (hovered || isOpen)
        return Button { onTrash?() } label: {
            Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(Theme.faint)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(trashHelp)
        .accessibilityLabel(trashHelp)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .animation(.easeOut(duration: 0.12), value: shown)
    }
}

private struct RemovedLine: View {
    var text: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(text).foregroundStyle(Theme.faint)
            LinkText(title: "Undo", color: Theme.accent, action: onUndo)
            Spacer()
        }
        .font(.system(size: 13))
        .padding(.vertical, 9)
        .transition(.opacity)
    }
}

// MARK: Apps

private struct AppsTab: View {
    @Bindable var window: WindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(window.apps) { app in
                if window.removing[.app(app.id)] != nil {
                    RemovedLine(text: "Cleared \(app.name)") { window.undo(.app(app.id)) }
                } else {
                    MemoryRow(title: app.name, note: app.note, empty: "Nothing yet. Case learns as you use it, or tell it below.",
                              isOpen: window.openApp == app.id, trashHelp: "Clear what Case knows about \(app.name)",
                              onOpen: { open(app) }, onTrash: app.note.isEmpty ? nil : { window.clearApp(app.id) })
                }
            }
        }
    }

    private func open(_ app: AppRow) {
        window.openApp = window.openApp == app.id ? nil : app.id
        guard window.memoryState != .working else { return }
        window.memoryDraft = ""
        window.memoryState = .idle
    }
}

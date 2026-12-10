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
                    .animation(.smooth(duration: 0.6), value: window.memoryUpdated)
                    .animation(Theme.motion, value: window.forgetting)
                }
                .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .fadesAboveBox()
            if let edit {
                MemoryBox(window: window, edit: edit, placeholder: placeholder)
            }
        }
        .background {
            if openPerson != nil || window.openApp != nil {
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

    private var openPerson: PersonRow? {
        window.openPerson.flatMap { id in window.people.first { $0.id == id } }
    }

    private var edit: MemoryEdit? {
        switch window.memoryTab {
        case .you: .you
        case .people: openPerson.map { .person($0.id) } ?? .people
        case .apps: window.openApp.map(MemoryEdit.app)
        }
    }

    static func people(_ people: [PersonRow], matching search: String) -> [PersonRow] {
        let words = SearchWords(search)
        guard !words.isEmpty else { return people }
        return people.filter { words.match([$0.name, $0.about, $0.texting]) }
    }

    private var placeholder: String {
        switch window.memoryTab {
        case .you:
            window.aboutYou.isEmpty ? "Tell Case about yourself, like “I'm Manav, a lead engineer in Bengaluru”"
                : "Tell Case something to remember or change"
        case .people:
            openPerson.map { "Tell Case about \($0.name)" } ?? "Tell Case about someone, like “Rahul is my cousin”"
        case .apps:
            window.openApp.flatMap { id in window.apps.first { $0.id == id } }?.hint ?? ""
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
            Label("Updated · counts from your next chat", systemImage: "checkmark").font(WindowStyle.small).foregroundStyle(Theme.accent)
        case .unchanged:
            Text("Nothing needed changing.").font(WindowStyle.small).foregroundStyle(Theme.muted)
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

private struct Updated: View {
    var body: some View { Text("Updated").font(.system(size: 12)).foregroundStyle(Theme.accent) }
}

private struct KnownLine: View {
    var line: String
    var isUpdated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line)
                .font(.system(size: 14))
                .foregroundStyle(Theme.readingInk)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if isUpdated { Updated() }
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
            .padding(.vertical, isOpen ? 12 : 9)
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
                        KnownLine(line: line, isUpdated: window.memoryUpdated.contains(line))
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
        let close = shown.filter(\.close), others = shown.filter { !$0.close }
        VStack(alignment: .leading, spacing: 24) {
            if window.people.isEmpty {
                Text("Nobody yet. Case learns who people are as you talk about them, or tell it below.")
                    .font(WindowStyle.label).foregroundStyle(Theme.muted)
            } else if shown.isEmpty {
                Text("Nobody matches “\(search)”.").font(WindowStyle.label).foregroundStyle(Theme.muted)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle(title: "In every chat").padding(.bottom, 4)
                    if !window.people.contains(where: \.close) {
                        Text("Star someone to put them in every chat.").font(.system(size: 12.5)).foregroundStyle(Theme.faint)
                            .padding(.vertical, 6)
                    }
                    rows(close)
                }
                if !others.isEmpty {
                    Separator()
                    VStack(alignment: .leading, spacing: 0) {
                        SectionTitle(title: "When you name them").padding(.bottom, 4)
                        rows(others)
                    }
                }
            }
        }
    }

    private func rows(_ people: [PersonRow]) -> some View {
        ForEach(people) { person in
            if window.forgetting[person.id] != nil {
                ForgotLine(name: person.name) { window.undoForget(person.id) }
            } else {
                personLine(person)
            }
        }
    }

    private func personLine(_ person: PersonRow) -> some View {
        PersonLine(person: person, isOpen: window.openPerson == person.id, isUpdated: window.memoryUpdated.contains(person.id)) {
            window.openPerson = window.openPerson == person.id ? nil : person.id
            if window.memoryState != .working { window.memoryState = .idle }
        } onStar: {
            window.onSetClose(person.id, !person.close)
        } onForget: {
            window.forget(person.id)
        }
    }
}

private struct PersonLine: View {
    var person: PersonRow
    var isOpen: Bool
    var isUpdated: Bool
    var onOpen: () -> Void
    var onStar: () -> Void
    var onForget: () -> Void
    @State private var hovered = false

    var body: some View {
        OpenRow(isOpen: isOpen) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button(action: onStar) {
                        Image(systemName: person.close ? "star.fill" : "star")
                            .font(.system(size: 11))
                            .foregroundStyle(person.close ? Theme.accent : Theme.faint)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(person.close ? "In every chat. Click to only use them when you name them." : "Click to put them in every chat")
                    .accessibilityLabel(person.close ? "Take \(person.name) out of every chat" : "Put \(person.name) in every chat")
                    Button(action: onOpen) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(person.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                                Text(person.about).font(.system(size: 12.5)).foregroundStyle(Theme.faint).lineLimit(isOpen ? nil : 1)
                                if isUpdated { Updated() }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(hovered ? Theme.ink : Theme.faint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if isOpen { detail }
            }
        }
        .onHover { hovered = $0 }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let numbers = person.numbers { fact("Number", numbers) }
            if let texting = person.texting { fact("Texting", texting) }
            ForEach(Array(person.before.enumerated()), id: \.offset) { _, was in
                fact("Before", "\(was.text), until \(was.until.lowercased())", faint: true)
            }
            HStack(spacing: 18) {
                LinkText(title: person.close ? "Not in every chat" : "Put in every chat", hoverColor: Theme.ink, action: onStar)
                LinkText(title: "Forget", hoverColor: Theme.ink, action: onForget)
                    .help("Case forgets \(person.name). You can undo for a few seconds.")
            }
            .font(.system(size: 12.5))
            .padding(.top, 4)
        }
        .padding(.leading, 23)
        .textSelection(.enabled)
    }

    private func fact(_ label: String, _ text: String, faint: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).foregroundStyle(Theme.faint).frame(width: 70, alignment: .leading)
            Text(text).foregroundStyle(faint ? Theme.faint : Theme.readingInk)
        }
        .font(.system(size: 13))
    }
}

private struct ForgotLine: View {
    var name: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("Forgot \(name)").foregroundStyle(Theme.faint)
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
                AppLine(app: app, isOpen: window.openApp == app.id, updated: window.memoryUpdated) {
                    window.openApp = window.openApp == app.id ? nil : app.id
                    guard window.memoryState != .working else { return }
                    window.memoryDraft = ""
                    window.memoryState = .idle
                }
            }
        }
    }
}

private struct AppLine: View {
    var app: AppRow
    var isOpen: Bool
    var updated: Set<String>
    var onOpen: () -> Void
    @State private var hovered = false

    var body: some View {
        OpenRow(isOpen: isOpen) {
            VStack(alignment: .leading, spacing: 4) {
                Button(action: onOpen) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                            Text(app.lines.isEmpty ? "Nothing yet" : app.lines.count == 1 ? "1 thing" : "\(app.lines.count) things")
                                .font(.system(size: 12)).foregroundStyle(Theme.faint)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(hovered ? Theme.ink : Theme.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if isOpen {
                    if app.lines.isEmpty {
                        Text("Case learns as you use \(app.name), or tell it below.")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.top, 6)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(app.lines.enumerated()), id: \.offset) { _, line in
                                KnownLine(line: line, isUpdated: updated.contains(line))
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
        .onHover { hovered = $0 }
    }
}

import CaseCore
import SwiftUI

struct VocabularyPage: View {
    @Bindable var window: WindowModel

    @State private var newTerm = ""
    @State private var newSoundsLike = ""
    @State private var problem: String?
    @State private var editing: VocabularyEntry?
    @State private var search = ""
    @FocusState private var focus: Field?

    enum Field: Hashable { case term, soundsLike }

    private static let searchFrom = 8

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Vocabulary", detail: "Names and words Case should spell right. Phrases match only when said in full.",
                       back: ("About you", { window.showsVocabulary = false })) {
                if window.vocabulary.count >= Self.searchFrom { searchField }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    adder
                    if window.vocabulary.isEmpty {
                        empty
                    } else {
                        list
                        footer
                    }
                }
                .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var adder: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VocabularyField(placeholder: "Word, like CartRoute", text: $newTerm, strong: true)
                    .focused($focus, equals: .term)
                    .frame(width: 220)
                VocabularyField(placeholder: "Misheard as, like cart root (optional)", text: $newSoundsLike)
                    .focused($focus, equals: .soundsLike)
                Button("Add", action: add)
                    .buttonStyle(.primary)
                    .disabled(Vocabulary.clean(newTerm).isEmpty)
                    .opacity(Vocabulary.clean(newTerm).isEmpty ? 0.45 : 1)
            }
            .onSubmit(add)
            Text(problem ?? "Separate misheard spellings with commas.")
                .font(WindowStyle.small)
                .foregroundStyle(problem == nil ? Theme.faint : Theme.danger)
                .padding(.leading, 4)
        }
        .padding(14)
        .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No words yet").font(Theme.title).foregroundStyle(Theme.ink)
            Text("Add the names Case gets wrong, like a colleague's, a project's or a place. When you know what it writes instead, add that too and Case will swap it.")
                .font(WindowStyle.label)
                .foregroundStyle(Theme.muted)
                .lineSpacing(3)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }

    private var shown: [VocabularyEntry] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return window.vocabulary }
        return window.vocabulary.filter { entry in
            entry.term.lowercased().contains(query) || entry.soundsLike.contains { $0.lowercased().contains(query) }
        }
    }

    private var list: some View {
        let read = Set(window.vocabulary.prefix(Vocabulary.maxBiasedTerms).map(\.id))
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                columnLabel("WORD").frame(width: 200, alignment: .leading)
                columnLabel("MISHEARD AS")
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 38)
            ForEach(shown) { entry in
                Group {
                    if editing == entry {
                        VocabularyEditor(entry: entry, onSave: { term, soundsLike in save(entry, term, soundsLike) },
                                         onCancel: { editing = nil })
                    } else {
                        VocabularyRow(entry: entry, isRead: read.contains(entry.id),
                                      onEdit: { editing = entry }, onRemove: { remove(entry) })
                    }
                }
                .overlay(alignment: .top) {
                    Rectangle().fill(Theme.line.opacity(0.55)).frame(height: 1)
                }
            }
            if shown.isEmpty {
                Text("No word matches “\(search)”.")
                    .font(WindowStyle.label)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
        }
        .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
        .animation(Theme.motion, value: window.vocabulary)
        .animation(Theme.motion, value: editing)
    }

    private var footer: some View {
        HStack {
            Text(count).font(WindowStyle.small).foregroundStyle(isOverBudget ? Theme.accent : Theme.faint)
            Spacer()
        }
        .padding(.horizontal, 4)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.faint)
            TextField("", text: $search, prompt: Text("Search").foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(WindowStyle.small)
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 10)
        .frame(width: 180, height: 28)
        .background(WindowStyle.composer, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.line))
    }

    private var isOverBudget: Bool { window.vocabulary.count > Vocabulary.maxBiasedTerms }

    private var count: String {
        let total = window.vocabulary.count
        if isOverBudget { return "The speech model reads the first \(Vocabulary.maxBiasedTerms) of \(total) words. Dimmed words are still kept in their spelling." }
        return total == 1 ? "1 word" : "\(total) words"
    }

    private func columnLabel(_ text: String) -> some View {
        Text(text).font(Theme.detail).tracking(Theme.detailTracking * 2).foregroundStyle(Theme.faint)
    }

    private func add() {
        var list = window.vocabulary
        do {
            try Vocabulary.add(newTerm, soundsLike: Vocabulary.parseSoundsLike(newSoundsLike), to: &list)
        } catch {
            problem = error.errorDescription
            return
        }
        problem = nil
        newTerm = ""
        newSoundsLike = ""
        focus = .term
        commit(list)
    }

    private func save(_ entry: VocabularyEntry, _ term: String, _ soundsLike: String) {
        var list = window.vocabulary
        do {
            try Vocabulary.replace(entry, with: term, soundsLike: Vocabulary.parseSoundsLike(soundsLike), in: &list)
        } catch {
            problem = error.errorDescription
            return
        }
        problem = nil
        editing = nil
        commit(list)
    }

    private func remove(_ entry: VocabularyEntry) {
        var list = window.vocabulary
        Vocabulary.remove(entry.term, from: &list)
        commit(list)
    }

    private func commit(_ list: [VocabularyEntry]) {
        window.vocabulary = list
        window.onChangeVocabulary(list)
    }
}

private struct VocabularyField: View {
    var placeholder: String
    @Binding var text: String
    var strong = false

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Theme.faint))
            .textFieldStyle(.plain)
            .font(strong ? .system(size: 14, weight: .medium) : Theme.reading)
            .foregroundStyle(strong ? Theme.ink : Theme.readingInk)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(WindowStyle.composer, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
    }
}

private struct VocabularyRow: View {
    var entry: VocabularyEntry
    var isRead: Bool
    var onEdit: () -> Void
    var onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            Text(entry.term)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .frame(width: 200, alignment: .leading)
            spellings
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                icon("pencil", help: "Edit", action: onEdit)
                icon("xmark", help: "Remove", action: onRemove)
            }
            .opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
        .background(isHovered ? WindowStyle.selected.opacity(0.6) : .clear)
        .opacity(isRead ? 1 : 0.5)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2, perform: onEdit)
    }

    @ViewBuilder private var spellings: some View {
        if entry.soundsLike.isEmpty {
            Text("—").font(WindowStyle.label).foregroundStyle(Theme.faint)
        } else {
            HStack(spacing: 6) {
                ForEach(entry.soundsLike.prefix(4), id: \.self) { spelling in
                    Text(spelling)
                        .font(WindowStyle.small)
                        .foregroundStyle(Theme.readingInk)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Theme.raised, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line))
                }
                if entry.soundsLike.count > 4 {
                    Text("+\(entry.soundsLike.count - 4)").font(WindowStyle.small).foregroundStyle(Theme.faint)
                }
            }
        }
    }

    private func icon(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct VocabularyEditor: View {
    var entry: VocabularyEntry
    var onSave: (String, String) -> Void
    var onCancel: () -> Void

    @State private var term: String
    @State private var soundsLike: String

    init(entry: VocabularyEntry, onSave: @escaping (String, String) -> Void, onCancel: @escaping () -> Void) {
        self.entry = entry
        self.onSave = onSave
        self.onCancel = onCancel
        _term = State(initialValue: entry.term)
        _soundsLike = State(initialValue: entry.soundsLike.joined(separator: ", "))
    }

    var body: some View {
        HStack(spacing: 10) {
            VocabularyField(placeholder: "Word", text: $term, strong: true).frame(width: 200)
            VocabularyField(placeholder: "Misheard as (optional)", text: $soundsLike)
            Button("Cancel", action: onCancel).buttonStyle(.ghost)
            Button("Save") { onSave(term, soundsLike) }.buttonStyle(.primary)
        }
        .onSubmit { onSave(term, soundsLike) }
        .onKeyPress(.escape) {
            onCancel()
            return .handled
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(WindowStyle.selected.opacity(0.5))
    }
}

public struct SpeechModelDownload: Equatable, Sendable {
    public var received: Int64
    public var total: Int64
    public var failed: Bool

    public init(received: Int64, total: Int64, failed: Bool = false) {
        self.received = received
        self.total = total
        self.failed = failed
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

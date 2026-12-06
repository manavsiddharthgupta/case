import SwiftUI

/// The apps Case watches for new messages: add them from the Mac, switch each on or off, or take one off the list.
struct WatchedAppsPage: View {
    let window: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Watched apps", detail: "New messages from these apps show in the notch while you're in another app.") {
                Button(action: window.onAddWatchedApps) {
                    Label("Add app…", systemImage: "plus")
                }
                .buttonStyle(.primary)
                .help("Pick apps from your Applications folder")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if window.watchedApps.isEmpty {
                        empty
                    } else {
                        list
                        Text("Case reads each app's notification banners, which say who wrote and what, and the count on its Dock icon. If an app's banners and badges are both off in System Settings → Notifications, Case can't see its messages.")
                            .font(WindowStyle.small)
                            .foregroundStyle(Theme.faint)
                            .lineSpacing(2)
                            .padding(.horizontal, 4)
                    }
                }
                .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No apps yet").font(Theme.title).foregroundStyle(Theme.ink)
            Text("Add WhatsApp, Slack, Mail or any app that shows a count on its Dock icon, or say “watch WhatsApp for messages” to Case.")
                .font(WindowStyle.label)
                .foregroundStyle(Theme.muted)
                .lineSpacing(3)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(window.watchedApps) { row in
                WatchedAppLine(row: row) { isOn in
                    window.onTurnWatchedApp(row, isOn)
                } onRemove: {
                    window.onRemoveWatchedApp(row)
                }
                .overlay(alignment: .top) {
                    if row.id != window.watchedApps.first?.id { Rectangle().fill(Theme.line.opacity(0.55)).frame(height: 1) }
                }
            }
        }
        .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
        .animation(Theme.motion, value: window.watchedApps)
    }
}

private struct WatchedAppLine: View {
    var row: WatchedAppRow
    var onTurn: (Bool) -> Void
    var onRemove: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name).font(Theme.reading).tracking(Theme.readingTracking).foregroundStyle(Theme.readingInk)
                Text(status).font(Theme.detail).foregroundStyle(row.isMissing ? Theme.danger : Theme.muted)
            }
            Spacer(minLength: 8)
            Button(action: onRemove) {
                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.faint).frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .opacity(hovered ? 1 : 0)
            .help("Stop watching and take it off the list")
            Toggle(row.name, isOn: Binding(get: { row.isOn }, set: onTurn))
                .toggleStyle(CaseSwitch())
                .disabled(row.isMissing)
                .help(row.isOn ? "Watching \(row.name)" : "Not watching \(row.name)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu { Button("Remove \(row.name)", role: .destructive, action: onRemove) }
    }

    private var status: String {
        if row.isMissing { return "Not installed" }
        return row.isOn ? "Watching for messages" : "Off"
    }

    @ViewBuilder private var icon: some View {
        if let image = row.icon {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 30, height: 30)
                .opacity(row.isOn ? 1 : 0.5)
        } else {
            Image(systemName: "app.dashed").font(.system(size: 20)).foregroundStyle(Theme.faint).frame(width: 30, height: 30)
        }
    }
}

/// An on/off switch in Case's colours: amber when on.
private struct CaseSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Theme.accent : Theme.line)
                .frame(width: 34, height: 20)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? Theme.onAccent : Theme.muted)
                        .frame(width: 14, height: 14)
                        .padding(3)
                }
                .animation(Theme.motion, value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

import AppKit
import CaseCore
import NotchUI
import SwiftUI

@main
struct CaseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            CaseMenu(assistant: appDelegate.assistant, menu: appDelegate.assistant.menu)
        } label: {
            MenuBarMark(assistant: appDelegate.assistant)
        }

        Window("Case", id: CaseMenu.window) {
            CaseWindowView(model: appDelegate.assistant.notchModel, window: appDelegate.assistant.window)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1180, height: 760)
        // Case starts in the notch; the window opens only when asked for.
        .defaultLaunchBehavior(.suppressed)
    }
}

/// Case's mark in the menu bar. It's always there, so it's what hands the assistant a way to open the window,
/// like Open notes in the notch does.
private struct MenuBarMark: View {
    let assistant: Assistant
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: CaseMark.menuBarImage())
            .onAppear {
                assistant.openWindow = {
                    openWindow(id: CaseMenu.window)
                    NSApp.activate()
                }
            }
    }
}

/// The menu under Case's mark in the menu bar: what Case is doing, and the few things worth a click.
private struct CaseMenu: View {
    static let window = "main"
    let assistant: Assistant
    let menu: MenuState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(assistant.status)
        Divider()
        Button("Ask Case (tap ⌥⌘)") { assistant.askFromMenu() }
        Button("Open Case") { show(.chat) }
            .keyboardShortcut("o")
        Button("Today's Notes") {
            assistant.showTodaysNotes()
            openWindow(id: Self.window)
            NSApp.activate()
        }
        Button(menu.isTakingMeetingNotes ? "Stop Meeting Notes" : "Take Meeting Notes") { assistant.meetingNotes() }
        Divider()
        if let watching = menu.watchesDownloads {
            Button(watching ? "Pause Watching Downloads" : "Resume Watching Downloads") { assistant.watchDownloads(!watching) }
            Divider()
        }
        #if DEBUG
        Menu("Debug") {
            Menu("Show sample") {
                Button("Saved notice") { assistant.showSample(.notice(.sample)) }
                Button("Meeting") { assistant.toggleSampleRecording() }
                Button("Meeting Offer") { assistant.toggleSampleOffer() }
                Button("Reminder") { assistant.showSampleReminder() }
                Button("Confirmation") {
                    Task { _ = await assistant.confirm(Confirmation(title: "Quit Safari?", detail: "2 windows open", action: "Quit")) }
                }
            }
        }
        Divider()
        #endif
        Button("Quit Case") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Case lives in the menu bar, so its window has to be brought to the front, or it opens behind the app in use.
    private func show(_ page: WindowModel.Page) {
        assistant.show(page)
        openWindow(id: Self.window)
        NSApp.activate()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let assistant = Assistant()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        Task { await assistant.start() }
    }

    @objc private func screensChanged() {
        assistant.placePanel()
    }
}

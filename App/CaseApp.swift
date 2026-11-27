import AppKit
import CaseCore
import NotchUI
import SwiftUI

@main
struct CaseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            #if DEBUG
            Menu("Show sample") {
                Button("Saved notice") { appDelegate.assistant.showSample(.notice(.sample)) }
                Button("Meeting") { appDelegate.assistant.showSample(.meeting(.sample)) }
                Button("Reminder") { appDelegate.assistant.showSampleReminder() }
                Button("Confirmation") {
                    Task { _ = await appDelegate.assistant.confirm(Confirmation(title: "Quit Safari?", detail: "2 windows open", action: "Quit")) }
                }
            }
            Divider()
            #endif
            Button("Quit Case") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(nsImage: CaseMark.menuBarImage())
        }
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

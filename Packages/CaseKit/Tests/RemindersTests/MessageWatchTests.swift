import Foundation
@testable import Reminders
import Testing

struct MessageWatchTests {
    private let whatsApp = MessageWatch.App(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp")
    private let slack = MessageWatch.App(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")

    @Test func badgesAlreadyThereWhenWatchingStartsAreNotNews() {
        var watch = MessageWatch()
        #expect(watch.update(badges: [whatsApp.bundleID: "4"], watching: [whatsApp], front: nil).isEmpty)
    }

    @Test func aBadgeGoingUpIsNewsWithHowManyCameIn() {
        var watch = MessageWatch()
        _ = watch.update(badges: [whatsApp.bundleID: "4"], watching: [whatsApp], front: nil)
        #expect(watch.update(badges: [whatsApp.bundleID: "6"], watching: [whatsApp], front: nil) == [.init(app: whatsApp, count: 2)])
        #expect(watch.update(badges: [whatsApp.bundleID: "6"], watching: [whatsApp], front: nil).isEmpty)
    }

    @Test func aBadgeAppearingIsNews() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil)
        #expect(watch.update(badges: [whatsApp.bundleID: "1"], watching: [whatsApp], front: nil) == [.init(app: whatsApp, count: 1)])
    }

    @Test func aDotHasNoCount() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [slack], front: nil)
        #expect(watch.update(badges: [slack.bundleID: "•"], watching: [slack], front: nil) == [.init(app: slack, count: nil)])
    }

    @Test func readingThemThenGettingMoreIsNewsAgain() {
        var watch = MessageWatch()
        _ = watch.update(badges: [whatsApp.bundleID: "2"], watching: [whatsApp], front: nil)
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil)
        #expect(watch.update(badges: [whatsApp.bundleID: "1"], watching: [whatsApp], front: nil).count == 1)
    }

    @Test func nothingWhileTheUserIsInTheApp() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil)
        #expect(watch.update(badges: [whatsApp.bundleID: "3"], watching: [whatsApp], front: whatsApp.bundleID).isEmpty)
        #expect(watch.update(badges: [whatsApp.bundleID: "3"], watching: [whatsApp], front: nil).isEmpty)
    }

    @Test func appsNotPickedAreIgnored() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil)
        #expect(watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp], front: nil).isEmpty)
    }

    @Test func anAppWatchedLaterStartsFromItsCurrentBadge() {
        var watch = MessageWatch()
        _ = watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp], front: nil)
        #expect(watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp, slack], front: nil).isEmpty)
        #expect(watch.update(badges: [slack.bundleID: "7"], watching: [whatsApp, slack], front: nil) == [.init(app: slack, count: 2)])
    }

    @Test func badgeCounts() {
        #expect(MessageWatch.count("12") == 12)
        #expect(MessageWatch.count("99+") == 99)
        #expect(MessageWatch.count("•") == 1)
        #expect(MessageWatch.count("") == 0)
    }

    @Test func watchedAppsAreKept() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "watched-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let apps = WatchedApps(file: file)
        #expect(await apps.watch(whatsApp))
        #expect(await !apps.watch(whatsApp))
        await apps.watch(slack)
        #expect(await apps.stop(whatsApp.bundleID))
        #expect(await !apps.stop(whatsApp.bundleID))
        #expect(await WatchedApps(file: file).apps == [slack])
    }
}

struct WatchedAppsSwitchTests {
    private let whatsApp = MessageWatch.App(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp")

    private func store() -> (WatchedApps, URL) {
        let file = FileManager.default.temporaryDirectory.appending(path: "watched-\(UUID()).json")
        return (WatchedApps(file: file), file)
    }

    @Test func aSwitchedOffAppStaysListedButIsntWatched() async {
        let (apps, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        await apps.watch(whatsApp)
        await apps.turn(whatsApp.bundleID, on: false)
        #expect(await apps.apps.map(\.isOn) == [false])
        #expect(await apps.watching.isEmpty)
        #expect(await WatchedApps(file: file).apps.map(\.isOn) == [false])
    }

    @Test func askingToWatchASwitchedOffAppTurnsItBackOn() async {
        let (apps, file) = store()
        defer { try? FileManager.default.removeItem(at: file) }
        await apps.watch(whatsApp)
        await apps.turn(whatsApp.bundleID, on: false)
        #expect(await apps.watch(whatsApp))
        #expect(await apps.watching == [whatsApp])
    }

    @Test func listsSavedBeforeTheSwitchExistedAreOn() throws {
        let saved = #"[{"bundleID":"net.whatsapp.WhatsApp","name":"WhatsApp"}]"#
        let apps = try JSONDecoder().decode([MessageWatch.App].self, from: Data(saved.utf8))
        #expect(apps == [whatsApp])
    }
}

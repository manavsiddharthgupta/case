import Foundation
@testable import Reminders
import Testing

struct MessageWatchTests {
    private let whatsApp = MessageWatch.App(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp")
    private let slack = MessageWatch.App(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
    private let start = Date(timeIntervalSinceReferenceDate: 817_000_000)

    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    private func banner(_ id: String, _ app: String, _ title: String, _ body: String, subtitle: String = "") -> MessageWatch.Banner {
        MessageWatch.Banner(id: id, spoken: [app, title, subtitle, body].filter { !$0.isEmpty }.joined(separator: ", "),
                            title: title, subtitle: subtitle, body: body)
    }

    // MARK: Banners

    @Test func aBannerFromAWatchedAppIsNewsWithWhoAndWhat() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], banners: [], watching: [whatsApp], front: nil, now: at(0))
        let news = watch.update(badges: [:], banners: [banner("a", "WhatsApp", "Priya", "Sending the deck now")],
                                watching: [whatsApp], front: nil, now: at(1))
        #expect(news == [.init(app: whatsApp, count: 1, sender: "Priya", text: "Sending the deck now")])
        #expect(watch.update(badges: [:], banners: [banner("a", "WhatsApp", "Priya", "Sending the deck now")],
                             watching: [whatsApp], front: nil, now: at(2)).isEmpty)
    }

    @Test func aGroupBannerKeepsWhoSaidIt() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        let news = watch.update(badges: [:], banners: [banner("a", "WhatsApp", "Goa 2027", "Booked!", subtitle: "Rahul")],
                                watching: [whatsApp], front: nil, now: at(1))
        #expect(news.first?.sender == "Goa 2027")
        #expect(news.first?.text == "Rahul · Booked!")
    }

    @Test func bannersAlreadyUpWhenWatchingBeginsAreNotNews() {
        var watch = MessageWatch()
        let old = [banner("a", "WhatsApp", "Priya", "Old message")]
        #expect(watch.update(badges: [:], banners: old, watching: [whatsApp], front: nil, now: at(0)).isEmpty)
        #expect(watch.update(badges: [:], banners: old, watching: [whatsApp], front: nil, now: at(1)).isEmpty)
    }

    @Test func bannersFromOtherAppsAreIgnored() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        #expect(watch.update(badges: [:], banners: [banner("a", "Calendar", "Standup", "In 5 minutes")],
                             watching: [whatsApp], front: nil, now: at(1)).isEmpty)
        #expect(watch.update(badges: [:], banners: [banner("b", "WhatsApp Business", "Shop", "Order")],
                             watching: [whatsApp], front: nil, now: at(2)).isEmpty)
    }

    @Test func openingNotificationCentresListIsNotNews() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        let list = (1...6).map { banner("\($0)", "WhatsApp", "Person \($0)", "Hello") }
        #expect(watch.update(badges: [:], banners: list, watching: [whatsApp], front: nil, now: at(1)).isEmpty)
    }

    @Test func aBannerAndItsBadgeAreToldOnce() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        // The badge goes up first, then the banner shows a moment later
        #expect(watch.update(badges: [whatsApp.bundleID: "1"], watching: [whatsApp], front: nil, now: at(1)).isEmpty)
        let news = watch.update(badges: [whatsApp.bundleID: "1"], banners: [banner("a", "WhatsApp", "Priya", "Hi")],
                                watching: [whatsApp], front: nil, now: at(2))
        #expect(news.count == 1 && news[0].sender == "Priya")
        #expect(watch.update(badges: [whatsApp.bundleID: "1"], watching: [whatsApp], front: nil, now: at(6)).isEmpty)
        // A second message whose badge rise comes right after its banner is the same message
        _ = watch.update(badges: [whatsApp.bundleID: "1"], banners: [banner("b", "WhatsApp", "Priya", "Again")],
                         watching: [whatsApp], front: nil, now: at(8))
        #expect(watch.update(badges: [whatsApp.bundleID: "2"], watching: [whatsApp], front: nil, now: at(9)).isEmpty)
        #expect(watch.update(badges: [whatsApp.bundleID: "2"], watching: [whatsApp], front: nil, now: at(14)).isEmpty)
    }

    @Test func noBannerWhileTheUserIsInTheApp() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        #expect(watch.update(badges: [:], banners: [banner("a", "WhatsApp", "Priya", "Hi")], watching: [whatsApp],
                             front: whatsApp.bundleID, now: at(1)).isEmpty)
    }

    // MARK: Badges, when there's no banner

    @Test func badgesAlreadyThereWhenWatchingStartsAreNotNews() {
        var watch = MessageWatch()
        #expect(watch.update(badges: [whatsApp.bundleID: "4"], watching: [whatsApp], front: nil, now: at(0)).isEmpty)
        #expect(watch.update(badges: [whatsApp.bundleID: "4"], watching: [whatsApp], front: nil, now: at(10)).isEmpty)
    }

    @Test func aBadgeGoingUpIsNewsOnceItsBannerHadTimeToShow() {
        var watch = MessageWatch()
        _ = watch.update(badges: [whatsApp.bundleID: "4"], watching: [whatsApp], front: nil, now: at(0))
        #expect(watch.update(badges: [whatsApp.bundleID: "6"], watching: [whatsApp], front: nil, now: at(1)).isEmpty)
        #expect(watch.update(badges: [whatsApp.bundleID: "6"], watching: [whatsApp], front: nil, now: at(4)) == [.init(app: whatsApp, count: 2)])
        #expect(watch.update(badges: [whatsApp.bundleID: "6"], watching: [whatsApp], front: nil, now: at(8)).isEmpty)
    }

    @Test func risesWhileWaitingAddUp() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        _ = watch.update(badges: [whatsApp.bundleID: "1"], watching: [whatsApp], front: nil, now: at(1))
        _ = watch.update(badges: [whatsApp.bundleID: "3"], watching: [whatsApp], front: nil, now: at(2))
        #expect(watch.update(badges: [whatsApp.bundleID: "3"], watching: [whatsApp], front: nil, now: at(4)) == [.init(app: whatsApp, count: 3)])
    }

    @Test func aDotHasNoCount() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [slack], front: nil, now: at(0))
        _ = watch.update(badges: [slack.bundleID: "•"], watching: [slack], front: nil, now: at(1))
        #expect(watch.update(badges: [slack.bundleID: "•"], watching: [slack], front: nil, now: at(4)) == [.init(app: slack, count: nil)])
    }

    @Test func readingThemElsewhereBeforeTheWaitEndsIsNotNews() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        _ = watch.update(badges: [whatsApp.bundleID: "1"], watching: [whatsApp], front: nil, now: at(1))
        #expect(watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(4)).isEmpty)
    }

    @Test func nothingWhileTheUserIsInTheApp() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        _ = watch.update(badges: [whatsApp.bundleID: "3"], watching: [whatsApp], front: whatsApp.bundleID, now: at(1))
        #expect(watch.update(badges: [whatsApp.bundleID: "3"], watching: [whatsApp], front: nil, now: at(5)).isEmpty)
    }

    @Test func appsNotPickedAreIgnored() {
        var watch = MessageWatch()
        _ = watch.update(badges: [:], watching: [whatsApp], front: nil, now: at(0))
        _ = watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp], front: nil, now: at(1))
        #expect(watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp], front: nil, now: at(5)).isEmpty)
    }

    @Test func anAppWatchedLaterStartsFromItsCurrentBadge() {
        var watch = MessageWatch()
        _ = watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp], front: nil, now: at(0))
        #expect(watch.update(badges: [slack.bundleID: "5"], watching: [whatsApp, slack], front: nil, now: at(1)).isEmpty)
        _ = watch.update(badges: [slack.bundleID: "7"], watching: [whatsApp, slack], front: nil, now: at(2))
        #expect(watch.update(badges: [slack.bundleID: "7"], watching: [whatsApp, slack], front: nil, now: at(5)) == [.init(app: slack, count: 2)])
    }

    @Test func badgeCounts() {
        #expect(MessageWatch.count("12") == 12)
        #expect(MessageWatch.count("99+") == 99)
        #expect(MessageWatch.count("•") == 1)
        #expect(MessageWatch.count("") == 0)
    }

    // MARK: The saved list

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

import Foundation
@testable import Meetings
import Testing

/// Which processes are a call, and when a meeting starts and ends.
struct CallAppsTests {
    private func process(_ id: String, mic: Bool = false, sound: Bool = false) -> CallApps.Process {
        .init(bundleID: id, usesMic: mic, playsSound: sound)
    }

    @Test func callAppsAndTheirHelpersAreOneApp() {
        let seen = CallApps.seen([process("us.zoom.xos", mic: true), process("us.zoom.xos.helper", sound: true)], titles: { _ in [] })
        #expect(seen == [.init(app: "us.zoom.xos", name: "Zoom", sources: ["us.zoom.xos", "us.zoom.xos.helper"], usesMic: true, playsSound: true)])
    }

    @Test func otherAppsUsingTheMicArentCalls() {
        let seen = CallApps.seen([process("com.anthropic.claude-code", mic: true), process("com.manav.case", mic: true),
                                  process("com.apple.VoiceMemos", mic: true), process("com.spotify.client", sound: true)], titles: { _ in [] })
        #expect(seen.isEmpty)
    }

    @Test func aBrowserIsACallOnlyWithACallShowing() {
        let processes = [process("com.google.Chrome"), process("com.google.Chrome.helper", mic: true, sound: true)]
        let meet = CallApps.seen(processes, titles: { _ in ["Inbox (3) - Gmail", "Meet – abc-defg-hij"] })
        #expect(meet.first?.name == "Google Meet")
        #expect(meet.first?.showsCall == true)
        #expect(meet.first?.usesMic == true)
        let voiceSearch = CallApps.seen(processes, titles: { _ in ["Google Search"] })
        #expect(voiceSearch.first?.showsCall == false)
    }

    @Test func whatsAppsVoiceNoteHelperIsWhatsApp() {
        let seen = CallApps.seen([process("net.whatsapp.WhatsApp.ServiceExtension", mic: true)], titles: { _ in [] })
        #expect(seen.first?.app == "net.whatsapp.WhatsApp")
        #expect(seen.first?.isConnected == false, "recording a voice note isn't a call")
    }

    @Test func faceTimesSoundIsFaceTime() {
        let seen = CallApps.seen([process("com.apple.avconferenced", mic: true, sound: true)], titles: { _ in [] })
        #expect(seen.first?.name == "FaceTime")
        #expect(seen.first?.sources == ["com.apple.avconferenced"], "the sound is taken from where it plays")
    }

    @Test func aQuietBrowsersTitlesArentRead() {
        var asked = false
        let seen = CallApps.seen([process("com.google.Chrome")], titles: { _ in
            asked = true
            return ["Meet - abc"]
        })
        #expect(!asked)
        #expect(seen.first?.showsCall == false)
    }

    @Test func safarisMediaProcessIsSafari() {
        let seen = CallApps.seen([process("com.apple.WebKit.GPU", mic: true)], titles: { _ in ["Microsoft Teams meeting | Microsoft Teams"] })
        #expect(seen.first?.app == "com.apple.Safari")
        #expect(seen.first?.name == "Microsoft Teams")
    }

    @Test func callTitles() {
        #expect(CallApps.service(inTitle: "Meet - abc-defg-hij") == "Google Meet")
        #expect(CallApps.service(inTitle: "Meet: Design sync") == "Google Meet")
        #expect(CallApps.service(inTitle: "Meet the team – our blog") == nil, "a page with Meet in its name isn't a call")
        #expect(CallApps.service(inTitle: "Chat | Microsoft Teams") == "Microsoft Teams")
        #expect(CallApps.service(inTitle: "Zoom Meeting") == "Zoom")
        #expect(CallApps.service(inTitle: "Zoom") == "Zoom", "Zoom's web client")
        #expect(CallApps.service(inTitle: "Zoom in on photos - Google Search") == nil)
        #expect(CallApps.service(inTitle: "Meeting with Priya | Microsoft Teams") == "Microsoft Teams")
        #expect(CallApps.service(inTitle: "Jitsi Meet") == "Jitsi Meet")
        #expect(CallApps.service(inTitle: "YouTube") == nil)
    }

    @Test func helperNamesDontMatchOtherApps() {
        #expect(CallApps.owner(of: "com.google.Chrome.helper.renderer") == "com.google.Chrome")
        #expect(CallApps.owner(of: "com.google.Chrome.canary.helper") == "com.google.Chrome.canary", "the longest match wins")
        #expect(CallApps.owner(of: "com.google.Chromecast") == nil)
    }
}

struct CallWatchTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func zoom(mic: Bool = true, sound: Bool = true) -> CallApps.Seen {
        .init(app: "us.zoom.xos", name: "Zoom", sources: ["us.zoom.xos"], usesMic: mic, playsSound: sound)
    }

    private func meet(mic: Bool = true, sound: Bool = true, showing: Bool = true) -> CallApps.Seen {
        .init(app: "com.google.Chrome", name: showing ? "Google Meet" : "", sources: ["com.google.Chrome.helper"], usesMic: mic,
              playsSound: sound, showsCall: showing)
    }

    /// Looks every 2 seconds from `from` to `to` seconds, seeing the same thing; the changes on the way.
    private func run(_ watch: inout CallWatch, _ from: Double, _ to: Double, _ calls: [CallApps.Seen]) -> [CallWatch.Change] {
        stride(from: from, through: to, by: 2).compactMap { watch.update(calls, at: start + $0) }
    }

    @Test func startsAfterTheMicIsHeldAFewSeconds() {
        var watch = CallWatch()
        #expect(run(&watch, 0, 4, [zoom()]).isEmpty, "not before 5 seconds")
        #expect(run(&watch, 6, 6, [zoom()]) == [.start(zoom())])
        #expect(run(&watch, 8, 300, [zoom()]).isEmpty, "started once")
    }

    @Test func aVoiceNoteOrAWaitingRoomNeverStarts() {
        var watch = CallWatch()
        #expect(run(&watch, 0, 120, [zoom(mic: true, sound: false)]).isEmpty, "a WhatsApp or Slack voice note only listens")
        #expect(run(&watch, 122, 240, [zoom(mic: false, sound: true)]).isEmpty, "a waiting room or a video only plays")
        #expect(run(&watch, 242, 248, [zoom()]) == [.start(zoom())], "connected: both at once")
    }

    @Test func aQuickVoiceNoteNeverStarts() {
        var watch = CallWatch()
        _ = run(&watch, 0, 2, [zoom()])
        #expect(run(&watch, 4, 4, [zoom(mic: false, sound: false)]).isEmpty)
        #expect(run(&watch, 6, 8, [zoom()]).isEmpty, "the hold starts over after a break")
    }

    @Test func endsAMinuteAfterTheCallGoesQuietBothWays() {
        var watch = CallWatch()
        _ = run(&watch, 0, 10, [zoom()])
        #expect(run(&watch, 12, 68, [zoom(mic: false, sound: false)]).isEmpty, "not before a minute since it was last heard, at 10")
        #expect(run(&watch, 70, 70, [zoom(mic: false, sound: false)]) == [.end])
        #expect(watch.call == nil)
    }

    @Test func mutingForTenMinutesDoesntEndIt() {
        var watch = CallWatch()
        _ = run(&watch, 0, 10, [zoom()])
        #expect(run(&watch, 12, 612, [zoom(mic: false, sound: true)]).isEmpty, "the other side is still playing")
    }

    @Test func aShortDropDoesntEndIt() {
        var watch = CallWatch()
        _ = run(&watch, 0, 10, [zoom()])
        #expect(run(&watch, 12, 50, []).isEmpty, "headphones reconnecting")
        #expect(run(&watch, 52, 200, [zoom()]).isEmpty)
    }

    @Test func switchingAwayFromTheMeetTabDoesntEndIt() {
        var watch = CallWatch()
        #expect(run(&watch, 0, 6, [meet()]) == [.start(meet())])
        #expect(run(&watch, 8, 600, [meet(showing: false)]).isEmpty, "still holding the mic in another tab")
    }

    @Test func aVideoInAnotherTabDoesntKeepAFinishedCallGoing() {
        var watch = CallWatch()
        _ = run(&watch, 0, 6, [meet()])
        #expect(run(&watch, 8, 68, [meet(mic: false, sound: true, showing: false)]) == [.end])
    }

    @Test func aBrowserWithoutACallShowingNeverStarts() {
        var watch = CallWatch()
        #expect(run(&watch, 0, 60, [meet(showing: false)]).isEmpty, "voice search, dictation, a website's mic")
        #expect(run(&watch, 62, 62, [meet()]) == [.start(meet())], "the mic was already held long enough")
    }

    @Test func stoppedByTheUserIsLeftAloneUntilTheCallEnds() {
        var watch = CallWatch()
        _ = run(&watch, 0, 10, [zoom()])
        watch.stoppedByUser(at: start + 10)
        #expect(run(&watch, 12, 600, [zoom()]).isEmpty, "the same call doesn't start again")
        #expect(run(&watch, 602, 670, []).isEmpty)
        #expect(run(&watch, 672, 680, [zoom()]) == [.start(zoom())], "the next call starts")
    }

    @Test func aNewCallSoonAfterIsANewMeeting() {
        var watch = CallWatch()
        _ = run(&watch, 0, 10, [zoom()])
        #expect(run(&watch, 12, 72, []) == [.end])
        #expect(run(&watch, 74, 80, [zoom()]) == [.start(zoom())])
    }

    @Test func aSecondCallAppDoesntTakeOver() {
        var watch = CallWatch()
        _ = run(&watch, 0, 10, [zoom()])
        #expect(run(&watch, 12, 300, [zoom(), meet()]).isEmpty)
        #expect(watch.call?.app == "us.zoom.xos")
    }

    @Test func twoAtOnceStartsTheOneConnectedFirst() {
        var watch = CallWatch()
        _ = run(&watch, 0, 2, [meet()])
        #expect(run(&watch, 4, 10, [zoom(), meet()]) == [.start(meet())])
    }

    @Test func sleepBreaksTheHold() {
        var watch = CallWatch()
        _ = watch.update([zoom()], at: start)
        #expect(watch.update([zoom()], at: start + 3600) == nil, "an hour asleep isn't an hour of call")
        #expect(watch.update([zoom()], at: start + 3606) == .start(zoom()))
    }

    @Test func aMeetingInTheRoomKeepsCallsFromStarting() {
        var watch = CallWatch()
        watch.manualMeeting(true)
        #expect(run(&watch, 0, 60, [zoom()]).isEmpty)
        watch.manualMeeting(false)
        #expect(run(&watch, 62, 62, [zoom()]) == [.start(zoom())])
    }

    @Test func aHelperThatStartsMidCallIsRecordedToo() {
        var watch = CallWatch()
        _ = run(&watch, 0, 6, [meet()])
        var more = meet()
        more.sources.append("com.google.Chrome.helper.renderer")
        _ = run(&watch, 8, 8, [more])
        #expect(watch.call?.sources == ["com.google.Chrome.helper", "com.google.Chrome.helper.renderer"])
    }

    @Test func aTabsAddressShowsTheCallOnlyWhileTheMicIsHeld() {
        let tabs = ["https://www.youtube.com/watch?v=x", "https://meet.google.com/qqp-qnwj-fuv"]
        func chrome(mic: Bool, sound: Bool) -> CallApps.Seen {
            CallApps.Seen(app: "com.google.Chrome", name: "", sources: [], usesMic: mic, playsSound: sound, showsCall: false)
        }
        #expect(CallApps.service(chrome(mic: true, sound: true), inTabs: tabs) == "Google Meet")
        #expect(CallApps.service(chrome(mic: true, sound: false), inTabs: tabs) == "Google Meet", "muted, waiting alone")
        #expect(CallApps.service(chrome(mic: false, sound: true), inTabs: tabs) == nil, "a video beside a Meet tab left open")
        #expect(CallApps.service(chrome(mic: true, sound: true), inTabs: ["https://meet.google.com/landing"]) == nil, "not a meeting room")
        #expect(CallApps.service(inAddress: "https://app.zoom.us/wc/84470238394/start?fromPWA=1") == "Zoom")
        #expect(CallApps.service(inAddress: "https://us05web.zoom.us/j/84470238394?pwd=x") == "Zoom")
        #expect(CallApps.service(inAddress: "https://zoom.us/pricing") == nil)
        #expect(CallApps.service(inAddress: "https://teams.live.com/v2/") == "Microsoft Teams")
    }
}

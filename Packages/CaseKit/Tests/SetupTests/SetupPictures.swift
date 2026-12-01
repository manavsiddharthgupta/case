import AppKit
import Hands
@testable import NotchUI
@testable import Setup
import SwiftUI
import Testing

/// Every screen setup has, drawn in the notch from the real flow on a fake Mac, so the pictures always say what
/// the app says. Run with CASE_RENDER=<folder>.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_RENDER"] != nil))
struct SetupPictures {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_RENDER"] ?? "/tmp")

    /// The fake Mac with the first `on` permissions on, after the flow's first look and any presses.
    private func screen(on count: Int = 0, _ change: (FakeMac) -> Void = { _ in }, presses: Int = 0,
                        then: ((FakeMac) -> Void)? = nil) async -> Setup? {
        let mac = FakeMac()
        for permission in Permission.allCases.prefix(count) { mac.states[permission] = .on }
        mac.screenAtLaunch = count >= 2
        change(mac)
        let (flow, shown) = await mac.flow()
        for _ in 0 ..< presses { await flow.pressAndSettle() }
        if let then {
            then(mac)
            await flow.tick()
        }
        return shown()
    }

    @Test func everyScreen() async throws {
        let cases: [(String, Setup?)] = await [
            ("01 First launch - Accessibility next", screen()),
            ("02 Accessibility - waiting in System Settings", screen(presses: 1)),
            ("03 Screen Recording - waiting, Reopen in reach", screen(on: 1, presses: 1)),
            ("04 Screen Recording on - Reopen", screen(on: 1, { $0.states[.screenRecording] = .on; $0.screenAtLaunch = false })),
            ("05a Claude Code not installed", screen { $0.claude = .notInstalled }),
            ("05b Claude Code signed out", screen { $0.claude = .signedOut }),
            ("06 Full Disk Access", screen(on: 2)),
            ("07 Full Disk Access - waiting", screen(on: 2, presses: 1)),
            ("08 Microphone", screen(on: 3)),
            ("09 Microphone said no - Open Settings", screen(on: 3, { $0.answers[.microphone] = .refused }, presses: 1)),
            ("10 Microphone - waiting after Open Settings", screen(on: 3, { $0.states[.microphone] = .refused }, presses: 1)),
            ("11 Contacts", screen(on: 4)),
            ("12 Chrome", screen(on: 6)),
            ("13 Chrome said no - Open Settings", screen(on: 6, { $0.answers[.chrome] = .refused }, presses: 1)),
            ("14 Chrome turned down before - Check again", screen(on: 6, { $0.states[.chrome] = .refused; $0.closed = [.chrome] }, presses: 1)),
            ("15 Messages, the last one", screen(on: 7)),
            ("16 A Mac without Chrome - 8 in all", screen(on: 7, { $0.hasChrome = false; $0.states[.chrome] = .off })),
            ("18 Setup done", screen(on: 7, presses: 0, then: { $0.states[.messages] = .on })),
        ]
        for (name, setup) in cases { try save(setup, name) }

        let mac = FakeMac()
        mac.states[.accessibility] = .on
        let (flow, _) = await mac.flow()
        try save(flow.hold("What's on my screen right now?"), "17 Asked before setup is done")
    }

    /// Onboarding's chat as it goes: asking, typing, listening, thinking, Claude out of reach, and the closing line.
    @Test func onboardingScreens() throws {
        func turn(_ question: String, _ answer: String, _ status: Exchange.Status = .done) -> Exchange {
            var exchange = Exchange(question: question)
            exchange.answer = answer
            exchange.status = status
            return exchange
        }
        let first = turn("", "Hi! I'm Case. This takes about two minutes, so I know who I'm helping. Should I call you Manav?")
        let people = turn("Yes, Manav. I work at 3S on the PMS assistant, and on CartBook with SkyClad.",
                          "Nice. Who do you talk to most? Friends, family or people at work, with names spelled the way they write them.")
        let cases: [(String, NotchModel.Mode, Exchange)] = [
            ("20 Onboarding - the first question", .conversation, turn("", "", .working)),
            ("21 Onboarding - the first question", .conversation, first),
            ("22 Onboarding - typing an answer", .typing, first),
            ("23 Onboarding - talking", .listening, first),
            ("24 Onboarding - thinking", .conversation, turn(people.question, "", .working)),
            ("25 Onboarding - the next question", .conversation, people),
            ("26 Onboarding - Claude out of reach", .conversation,
             turn("Devansh and Saurabh", "", .failed("Couldn't reach Claude. Check your internet, then try again."))),
            ("27 Onboarding - the closing line", .conversation,
             turn("WhatsApp, Gmail and Google Calendar. Hindi and English.", "You're all set, Manav. Ask me anything with ⌥⌘.")),
        ]
        for (name, mode, exchange) in cases {
            let model = NotchModel()
            model.isOnboarding = true
            model.exchanges = [exchange]
            model.heard = mode == .listening ? "Yes, call me Manav" : ""
            model.level = 0.6
            try save(model, mode: mode, name)
        }
    }

    private func save(_ setup: Setup?, _ name: String) throws {
        try save(NotchModel(), mode: .setup(#require(setup, "\(name) shows nothing")), name)
    }

    private func save(_ model: NotchModel, mode: NotchModel.Mode, _ name: String) throws {
        model.notchSize = CGSize(width: 180, height: 32)
        model.mode = mode
        let view = NotchView(model: model, confirmations: Confirmations()) { _ in }
            .frame(width: 540, height: 300)
            .background(Color(white: 0.85))
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: folder.appending(path: name + ".png"))
    }
}

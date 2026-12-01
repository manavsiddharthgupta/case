import Brain
import Foundation
import NotchUI
@testable import Setup
import Testing

/// Onboarding with the real Claude, its real instructions and tool server, answered by a made-up user. Uses the
/// subscription, so only with CASE_LIVE=1. Prints each conversation, to read how it sounds.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] == "1"), .serialized)
struct LiveOnboardingTests {
    private let world = OnboardingWorld()

    /// A real Claude for onboarding, the way the app starts one.
    private func flow() -> Onboarding {
        let mac = Onboarding.Mac(accountName: "Priya Sharma", apps: ["Google Chrome", "Slack", "WhatsApp", "Notion", "Spotify"]) { .ready }
        let flow = Onboarding(model: world.model, memory: world.memory, about: world.about, mac: mac, keep: { [world] in world.kept.append($0) }) { tools in
            let server = try ToolServer(tools: tools)
            let config = try await server.start()
            let agent = ClaudeAgent(.init(instructions: Onboarding.instructions, builtInTools: [], toolServer: config))
            return Onboarding.Session(agent: agent) {
                await agent.shutDown()
                server.stop()
            }
        }
        flow.goodbyeTime = .zero
        return flow
    }

    /// Answers each question with `reply`, until onboarding is over or `limit` answers. Returns Claude's messages.
    private func talk(_ flow: Onboarding, limit: Int = Onboarding.mostAnswers + 1, reply: (_ asked: String, _ count: Int) -> String) async -> [String] {
        var asked: [String] = []
        var shownFinal = ""
        let running = Task { await flow.run() }
        for _ in 0 ..< 100 where !flow.isRunning { try? await Task.sleep(for: .milliseconds(10)) }
        for count in 0 ... limit {
            for _ in 0 ..< 1200 where flow.isRunning && world.latest?.status != .done && !Self.failed(world.latest) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if Self.failed(world.latest) { Issue.record("Claude failed: \(String(describing: world.latest?.status))"); break }
            guard flow.isRunning else { break }
            let question = world.latest?.answer ?? ""
            shownFinal = question
            if flow.isFinishing { break }
            asked.append(question)
            let answer = reply(question, count)
            Self.log("CASE: \(question)\nUSER: \(answer)\n")
            flow.answer(answer)
            // Lets the reply begin, so the next wait doesn't see the last one still done.
            for _ in 0 ..< 100 where world.latest?.question != answer { try? await Task.sleep(for: .milliseconds(20)) }
        }
        if flow.isRunning {
            Issue.record("Still running after \(asked.count) questions: \(String(describing: world.latest))")
            running.cancel()
        } else {
            await running.value
        }
        Self.log("CASE (last): \(shownFinal)\nSAVED:\n\(world.about.text ?? "(nothing)")\nKEPT: \(world.kept)\n")
        return asked
    }

    /// To stderr, as it happens, so a stuck run still shows how far it got.
    private static func log(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    private static func failed(_ exchange: Exchange?) -> Bool {
        if case .failed = exchange?.status { true } else { false }
    }

    /// A user who answers whatever is asked, and asks something of their own once.
    private static func answer(_ asked: String, _ count: Int) -> String {
        let question = asked.lowercased()
        if count == 2 { return "Wait, what's the weather in Delhi right now?" }
        if question.contains("call you") || question.contains("your name") { return "Yes, Priya is fine." }
        if question.contains("people") || question.contains("who do you") || question.contains("talk to") || question.contains("friend") {
            return "Mostly my friend Devansh, my manager Saurabh at 3S, and my mom."
        }
        if question.contains("work") || question.contains("what do you do") || question.contains("project") {
            return "Main 3S mein developer hoon, working on the PMS assistant. Also a CartBook site for SkyClad."
        }
        if question.contains("app") || question.contains("chat") || question.contains("email") || question.contains("calendar")
            || question.contains("whatsapp") || question.contains("language") || question.contains("hindi") {
            return "WhatsApp for chat, Gmail, Google Calendar. I mix Hindi and English."
        }
        if question.contains("spell") { return "D-E-V-A-N-S-H." }
        return "That's all, thanks."
    }

    @Test func aWholeOnboardingLearnsTheFourThingsAndFinishes() async throws {
        let flow = flow()
        let asked = await talk(flow, reply: Self.answer)
        #expect(flow.isDone, "finished by itself")
        #expect(asked.count <= 7, "about two minutes: \(asked.count) questions")
        let first = try #require(asked.first)
        #expect(first.contains("Priya"), "checks the account's name instead of asking")
        for question in asked {
            #expect(!question.contains("**") && !question.contains("\n- "), "plain words: \(question)")
            #expect(question.filter { $0 == "?" }.count <= 2, "one question at a time: \(question)")
        }
        let saved = try #require(world.about.text)
        for fact in ["Priya", "3S", "Devansh", "Saurabh", "WhatsApp"] { #expect(saved.contains(fact), "saved \(fact)") }
        #expect(world.kept.contains { $0.lowercased().contains("weather") }, "the weather question kept for after")
        #expect(world.kept.count == 1, "only the one real question: \(world.kept)")
        #expect(!Self.guessesGender(saved), "no he or she from a name: \(saved)")
    }

    @Test func aSkippedQuestionIsntAskedAgainOrSaved() async throws {
        let flow = flow()
        var skipped = false
        let asked = await talk(flow) { question, count in
            let lower = question.lowercased()
            if !skipped, lower.contains("people") || lower.contains("who do you") || lower.contains("talk to") {
                skipped = true
                return "Skip that one, I'd rather not."
            }
            return count == 2 ? Self.answer(question, 0) : Self.answer(question, count)
        }
        #expect(flow.isDone)
        #expect(skipped, "Claude asked about people")
        let afterSkip = asked.drop { !($0.lowercased().contains("people") || $0.lowercased().contains("talk to") || $0.lowercased().contains("who do you")) }.dropFirst()
        #expect(!afterSkip.contains { $0.lowercased().contains("talk to") || $0.lowercased().contains("who do you") }, "not asked again")
        let saved = world.about.text ?? ""
        #expect(!saved.contains("Devansh"))
        #expect(world.kept.isEmpty, "nothing was asked: \(world.kept)")
    }

    @Test func everythingInOneAnswerFinishesQuickly() async throws {
        let flow = flow()
        let asked = await talk(flow) { _, count in
            count == 0
                ? "I'm Priya Sharma, call me Priya. I'm a developer at 3S on the PMS assistant. I talk most to my friend Devansh and my "
                + "manager Saurabh. I use WhatsApp, Gmail and Google Calendar, and I mix Hindi and English."
                : "That's everything."
        }
        #expect(flow.isDone)
        #expect(asked.count <= 3, "\(asked.count) questions after being told everything")
        #expect(world.about.text?.contains("Devansh") == true)
        #expect(world.kept.isEmpty, "nothing was asked: \(world.kept)")
        #expect(!Self.guessesGender(world.about.text ?? ""))
    }

    /// A name that came out of speech wrong gets checked, and what's saved is what they spelled.
    @Test func aNameThatSoundsWrongIsCheckedBeforeItsSaved() async throws {
        let flow = flow()
        var spelled = false
        _ = await talk(flow) { question, count in
            let lower = question.lowercased()
            if lower.contains("spell") || lower.contains("devaan") {
                spelled = true
                return "It's Devansh, D-E-V-A-N-S-H."
            }
            if lower.contains("people") || lower.contains("who do you") || lower.contains("talk to") {
                return "Mostly my friend Devaan Se and my manager Saurabh."
            }
            return Self.answer(question, count == 2 ? 0 : count)
        }
        #expect(flow.isDone)
        #expect(spelled, "Claude checked the odd name")
        let saved = world.about.text ?? ""
        #expect(saved.contains("Devansh"))
        #expect(!saved.contains("Devaan Se"))
        #expect(world.kept.isEmpty, "nothing was asked: \(world.kept)")
    }

    private static func guessesGender(_ text: String) -> Bool {
        text.lowercased().split(whereSeparator: { !$0.isLetter }).contains { ["her", "she", "his", "he", "him"].contains($0) }
    }
}

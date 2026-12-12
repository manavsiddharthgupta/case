import CaseCore
import Foundation
@testable import Connections
import Testing

// A stand-in for the real helper, so no test ever touches WhatsApp.
final class FakeWhatsAppHelper {
    let folder = FileManager.default.temporaryDirectory.appending(path: "whatsapp-\(UUID().uuidString)", directoryHint: .isDirectory)
    var script: URL { folder.appending(path: "helper.sh") }
    var data: URL { folder.appending(path: "data", directoryHint: .isDirectory) }

    init(_ body: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ("#!/bin/bash\n" + body).write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    func start() throws -> WhatsAppHelper { try WhatsAppHelper(executable: script, folder: data) }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

struct WhatsAppHelperTests {
    private static let linking = """
        echo "args $*" >&2
        echo '{"event":"notLinked"}'
        echo 'some noise the helper should never print'
        while IFS= read -r line; do
          case "$line" in
            *'"link"'*) echo '{"event":"qr","code":"2@first"}'; echo '{"event":"qr","code":"2@second"}'; echo '{"event":"connected","number":"+911"}' ;;
            *'"cancel"'*) exit 3 ;;
            *'"send"'*) echo '{"event":"sent","id":"r1"}' ;;
          esac
        done
        """

    private func collect(_ helper: WhatsAppHelper, until done: @escaping (WhatsAppHelper.Update) -> Bool) async -> [WhatsAppHelper.Update] {
        var seen: [WhatsAppHelper.Update] = []
        for await update in helper.updates {
            seen.append(update)
            if done(update) { break }
        }
        return seen
    }

    @Test func linkingGoesFromCodesToConnectedAndStopsWhenAsked() async throws {
        let fake = try FakeWhatsAppHelper(Self.linking)
        let helper = try fake.start()
        helper.send(.link)
        let seen = await collect(helper) { $0 == .event(.connected(number: "+911")) }
        #expect(seen == [.event(.notLinked), .event(.code("2@first")), .event(.code("2@second")), .event(.connected(number: "+911"))],
                "the noise line is skipped")
        helper.stop()
        let end = await collect(helper) { if case .stopped = $0 { true } else { false } }
        #expect(end.last == .stopped(status: 0), "closing its input makes it quit cleanly")
        #expect(!helper.isRunning)
    }

    @Test func aHelperThatDiesIsNoticed() async throws {
        let fake = try FakeWhatsAppHelper(Self.linking)
        let helper = try fake.start()
        helper.send(.cancel)
        let seen = await collect(helper) { if case .stopped = $0 { true } else { false } }
        #expect(seen.last == .stopped(status: 3))
        helper.send(.link)
        #expect(!helper.isRunning, "sending to a helper that quit does nothing, and doesn't crash Case")
    }

    @Test func sendingPassesTheLineThrough() async throws {
        let fake = try FakeWhatsAppHelper(Self.linking)
        let helper = try fake.start()
        helper.send(.send(id: "r1", chat: "c", text: "Hi\nthere"))
        let seen = await collect(helper) { $0 == .event(.sent(id: "r1")) }
        #expect(seen.last == .event(.sent(id: "r1")))
        helper.stop()
    }

    @Test func aHelperThatIgnoresStopIsEnded() async throws {
        let fake = try FakeWhatsAppHelper("trap '' TERM HUP; echo '{\"event\":\"notLinked\"}'; exec sleep 30")
        let helper = try fake.start()
        _ = await collect(helper) { $0 == .event(.notLinked) }
        let start = ContinuousClock.now
        helper.stop(waiting: .milliseconds(200))
        let end = await collect(helper) { if case .stopped = $0 { true } else { false } }
        #expect(end.last != nil)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aLastLineWithNoNewLineStillArrives() async throws {
        let fake = try FakeWhatsAppHelper(#"printf '{"event":"loggedOut"}'"#)
        let helper = try fake.start()
        let seen = await collect(helper) { if case .stopped = $0 { true } else { false } }
        #expect(seen == [.event(.loggedOut), .stopped(status: 0)])
    }

    @Test func aHelperThatSaysALotQuicklyLosesNothing() async throws {
        let fake = try FakeWhatsAppHelper(#"for i in $(seq 1 2000); do echo "{\"event\":\"sent\",\"id\":\"r$i\"}"; done"#)
        let helper = try fake.start()
        let seen = await collect(helper) { if case .stopped = $0 { true } else { false } }
        try #require(seen.count == 2001)
        #expect(seen[1999] == .event(.sent(id: "r2000")))
    }

    @Test func manyHelpersAtOnceDontHoldEachOtherUp() async throws {
        let fakes = try (0..<12).map { _ in try FakeWhatsAppHelper(#"echo '{"event":"notLinked"}'; read -r line; echo '{"event":"loggedOut"}'"#) }
        let helpers = try fakes.map { try $0.start() }
        for helper in helpers { helper.send(.logout) }
        for helper in helpers {
            let seen = await collect(helper) { if case .stopped = $0 { true } else { false } }
            #expect(seen == [.event(.notLinked), .event(.loggedOut), .stopped(status: 0)])
        }
    }

    @Test func sendingAfterStopIsIgnored() async throws {
        let fake = try FakeWhatsAppHelper(#"trap '' TERM; while read -r line; do echo "{\"event\":\"sent\",\"id\":\"late\"}"; done; sleep 1"#)
        let helper = try fake.start()
        helper.stop(waiting: .seconds(10))
        for _ in 0..<50 { helper.send(.link) }
        helper.stop()
        let seen = await collect(helper) { if case .stopped = $0 { true } else { false } }
        #expect(!seen.contains(.event(.sent(id: "late"))), "nothing reached it after it was told to stop")
    }

    @Test func forgettingTheLoginRemovesOnlyItsFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "forget-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["session.sqlite", "session.sqlite-wal", "session.sqlite-shm", "lock"] { try Data().write(to: folder.appending(path: name)) }
        WhatsAppHelper.forgetSession(in: folder)
        WhatsAppHelper.forgetSession(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["lock"])
        #expect(!WhatsAppHelper.hasSession(in: folder))
    }

    @Test func theDataFolderIsMadePrivateAndPassedIn() async throws {
        let fake = try FakeWhatsAppHelper(#"echo "{\"event\":\"error\",\"reason\":\"$2\"}""#)
        let helper = try fake.start()
        let seen = await collect(helper) { if case .stopped = $0 { true } else { false } }
        #expect(seen.first == .event(.failed(fake.data.path)))
        let permissions = try FileManager.default.attributesOfItem(atPath: fake.data.path)[.posixPermissions] as? Int
        #expect(permissions == 0o700)
    }

    @Test func aMissingHelperFailsToStart() {
        #expect(throws: (any Error).self) {
            try WhatsAppHelper(executable: URL(filePath: "/nonexistent/case-whatsapp"), folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        }
    }

    @Test func aSessionIsFoundByItsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "session-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!WhatsAppHelper.hasSession(in: folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: "lock"))
        #expect(!WhatsAppHelper.hasSession(in: folder), "a lock alone isn't a session")
        try Data().write(to: folder.appending(path: "session.sqlite"))
        #expect(WhatsAppHelper.hasSession(in: folder))
    }
}

struct LineBufferTests {
    @Test func linesSplitAcrossReadsComeOutWhole() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("{\"event\":\"no".utf8)).isEmpty)
        #expect(buffer.append(Data("tLinked\"}\n{\"event\"".utf8)) == ["{\"event\":\"notLinked\"}"])
        #expect(buffer.append(Data(":\"loggedOut\"}\n\n".utf8)) == ["{\"event\":\"loggedOut\"}", ""])
        #expect(buffer.rest().isEmpty)
    }

    @Test func aLastLineWithNoEndIsKept() {
        var buffer = LineBuffer()
        _ = buffer.append(Data("half".utf8))
        #expect(buffer.rest() == ["half"])
        #expect(buffer.rest().isEmpty)
    }

    @Test func multiByteCharactersSplitBetweenReadsSurvive() {
        let text = Array("नमस्ते 🙏\n".utf8)
        var buffer = LineBuffer()
        #expect(buffer.append(Data(text[..<5])).isEmpty)
        #expect(buffer.append(Data(text[5...])) == ["नमस्ते 🙏"])
    }
}

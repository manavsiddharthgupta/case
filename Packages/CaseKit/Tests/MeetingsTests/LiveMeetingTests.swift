@preconcurrency import AVFoundation
import CoreAudio
import Foundation
@testable import Meetings
import Synchronization
import Testing

/// A made-up meeting, spoken by the Mac's voices, heard the way a real one is. Runs only with CASE_LIVE set: it
/// needs Apple's speech model, and the tap test needs System Audio Recording.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil))
struct LiveMeetingTests {
    static let script: [(voice: String, text: String)] = [
        ("Daniel", "Good morning everyone. Let's start with the login API for the PMS project."),
        ("Samantha", "The PMS team will send the API details by Friday."),
        ("Daniel", "Great. Then I will replace the Supabase login next week."),
        ("Karen", "Please also check the cart route migration before Monday."),
    ]

    /// The script spoken into one file, a short pause between people.
    static func meetingFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "case-meeting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var parts: [URL] = []
        for (index, line) in script.enumerated() {
            let part = folder.appending(path: "\(index).wav")
            try run("/usr/bin/say", ["-v", line.voice, "-o", part.path, "--file-format=WAVE", "--data-format=LEI16@16000", line.text])
            parts.append(part)
        }
        let out = folder.appending(path: "meeting.caf")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: out, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let gap = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12000)!
        gap.frameLength = 12000
        memset(gap.int16ChannelData![0], 0, 24000)
        for part in parts {
            let input = try AVAudioFile(forReading: part, commonFormat: .pcmFormatInt16, interleaved: true)
            let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length))!
            try input.read(into: buffer)
            try file.write(from: buffer)
            try file.write(from: gap)
        }
        return out
    }

    static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
    }

    /// The whole meeting read from the file in small pieces, as a live stream arrives, with times on the clock.
    @Test func aFileSentInPiecesComesBackAsLines() async throws {
        let file = try Self.meetingFile()
        let speech = try await MeetingSpeech.prepare()
        let lines = Mutex<[TranscriptLine]>([])
        let audio = file.deletingLastPathComponent().appending(path: "audio")
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        let listener = try await SideListener(side: .them, speech: speech, meetingStart: 0, audioFolder: audio) { line in
            lines.withLock { $0.append(line) }
        }
        let input = try AVAudioFile(forReading: file)
        let piece: AVAudioFrameCount = 1600
        var heard = 2.0
        while input.framePosition < input.length {
            let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: piece)!
            try input.read(into: buffer, frameCount: piece)
            listener.take(buffer, heard: heard)
            heard += Double(buffer.frameLength) / input.processingFormat.sampleRate
        }
        await listener.finish()

        let got = lines.withLock { $0 }
        let text = got.map(\.text).joined(separator: " ").lowercased()
        print("Heard:\n" + Transcript.text(got))
        for word in ["login", "api", "friday", "base login", "migration", "monday"] {
            #expect(text.contains(word), "\(word) should be heard")
        }
        #expect(got.first.map { $0.start >= 2 && $0.start < 4 } == true, "the clock starts where the sound was heard")
        #expect(got.last.map { $0.end <= heard + 0.5 } == true)
        #expect(listener.hasHeardSound)
        let saved = try FileManager.default.contentsOfDirectory(atPath: audio.path)
        #expect(saved.count == 1 && saved[0].hasPrefix("them-2000"), "the audio is kept, named by when it started: \(saved)")
    }

    /// The same meeting played by another program, heard through a tap on it, muted so the Mac stays quiet. With
    /// System Audio Recording off, all that comes through is silence, and that's what the test says.
    @Test func anAppsSoundIsHeardThroughATap() async throws {
        let file = try Self.meetingFile()
        let speech = try await MeetingSpeech.prepare()
        let lines = Mutex<[TranscriptLine]>([])
        let audio = file.deletingLastPathComponent().appending(path: "audio")
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        let start = hostSecondsNow()
        let listener = try await SideListener(side: .them, speech: speech, meetingStart: start, audioFolder: audio) { line in
            lines.withLock { $0.append(line) }
        }
        let player = Process()
        player.executableURL = URL(filePath: "/usr/bin/afplay")
        player.arguments = [file.path]
        try player.run()
        // The player has to be making sound before macOS has it as an audio process.
        var tap: AppAudio?
        for _ in 0 ..< 40 where tap == nil {
            try await Task.sleep(for: .milliseconds(50))
            tap = try? AppAudio(.process(player.processIdentifier), muted: true) { buffer, heard in listener.take(buffer, heard: heard) }
        }
        let started = try #require(tap, "afplay never showed up as an audio process")
        try started.start()
        player.waitUntilExit()
        try await Task.sleep(for: .milliseconds(500))
        started.stop()
        await listener.finish()

        #expect(listener.hasHeardSound, "only silence came through: is System Audio Recording allowed for this terminal?")
        let got = lines.withLock { $0 }
        print("Heard through the tap:\n" + Transcript.text(got))
        let text = got.map(\.text).joined(separator: " ").lowercased()
        for word in ["login", "friday", "migration", "monday"] {
            #expect(text.contains(word), "\(word) should be heard")
        }
    }

    /// How calls are really heard: by the app's bundle ID, as Chrome's helpers are, with the tap made while the app is
    /// already playing (`afterStart`) or before it plays at all.
    @Test(arguments: [true, false]) func anAppIsHeardByItsBundleID(afterStart: Bool) async throws {
        let app = URL(filePath: "/tmp/case-probe/TestPlayer.app/Contents/MacOS/TestPlayer")
        try #require(FileManager.default.fileExists(atPath: app.path), "build the test player first")
        let file = try Self.meetingFile()
        let speech = try await MeetingSpeech.prepare()
        let lines = Mutex<[TranscriptLine]>([])
        let audio = file.deletingLastPathComponent().appending(path: "audio-\(afterStart)")
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        let listener = try await SideListener(side: .them, speech: speech, meetingStart: hostSecondsNow(), audioFolder: audio) { line in
            lines.withLock { $0.append(line) }
        }
        let player = Process()
        player.executableURL = app
        player.arguments = [file.path]
        var tap: AppAudio?
        if !afterStart { tap = try AppAudio(.apps(["com.manav.case.testplayer"]), muted: true) { listener.take($0, heard: $1) } }
        try tap?.start()
        try player.run()
        if afterStart {
            for _ in 0 ..< 40 where !AudioProcesses.current().contains(where: { $0.bundleID == "com.manav.case.testplayer" && $0.playsSound }) {
                try await Task.sleep(for: .milliseconds(50))
            }
            print("Seen as: \(AudioProcesses.current().filter { $0.bundleID.contains("testplayer") })")
            tap = try AppAudio(.apps(["com.manav.case.testplayer"]), muted: true) { listener.take($0, heard: $1) }
            try tap?.start()
        }
        player.waitUntilExit()
        try await Task.sleep(for: .milliseconds(500))
        tap?.stop()
        await listener.finish()
        let got = lines.withLock { $0 }
        print("Heard by bundle ID (after start: \(afterStart)):\n" + Transcript.text(got))
        #expect(listener.hasHeardSound, "only silence came through")
        #expect(got.map(\.text).joined(separator: " ").lowercased().contains("friday"))
    }

    /// The whole recorder, mic and call sound at once, as the app runs it, with the test player as the call.
    @MainActor @Test func aCallIsRecordedEndToEnd() async throws {
        let app = URL(filePath: "/tmp/case-probe/TestPlayer.app/Contents/MacOS/TestPlayer")
        try #require(FileManager.default.fileExists(atPath: app.path), "build the test player first")
        let file = try Self.meetingFile()
        let store = MeetingStore(folder: FileManager.default.temporaryDirectory.appending(path: "case-live-\(UUID().uuidString)"))
        let recorder = MeetingRecorder(store: store, mutesCallSound: true)
        let record = try await recorder.start(.call, app: "Test", sources: ["com.manav.case.testplayer"])
        let player = Process()
        player.executableURL = app
        player.arguments = [file.path]
        try player.run()
        player.waitUntilExit()
        try await Task.sleep(for: .seconds(1))
        await recorder.stop()
        let lines = store.lines(record.id)
        print("End to end:\n" + Transcript.text(lines).replacingOccurrences(of: "[", with: "  ["))
        #expect(lines.contains { $0.side == .them && $0.text.lowercased().contains("friday") })
    }
}

/// Now on the host clock, which the tap stamps its sound with.
private func hostSecondsNow() -> Double {
    Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) / 1_000_000_000
}

import CaseCore
import Foundation
import os
import TranscribeCpp

nonisolated enum SpeechDetector {
    static let pinned = PinnedFile(
        url: URL(string: "https://huggingface.co/handy-computer/silero-vad-v6.2-gguf/resolve/a9b2d61c20ae4ddf3644edb34969e8185a485448/silero-vad-v6.2-F32.gguf")!,
        bytes: 1_241_056,
        sha256: "0d871a800c420fdd5d1b17a3aea4296d1c39608f0ff4a9295eb76457eb1c88e6"
    )
    static let options = VadOptions(threshold: 0.4, minSpeechMs: 160)

    static let folder = Paths.models.appending(path: "speech-detector", directoryHint: .isDirectory)
    static var file: URL { folder.appending(path: pinned.url.lastPathComponent) }
    private static var receipt: URL { file.appendingPathExtension("verified") }

    private static let log = Logger(subsystem: "com.manav.case", category: "voice")

    private enum State {
        case unloaded, loaded(Model, VadSession), failed
    }

    private final class Box: @unchecked Sendable {
        var state = State.unloaded
        var downloading = false
    }

    private static let box = OSAllocatedUnfairLock(uncheckedState: Box())

    static var isInstalled: Bool {
        (try? String(contentsOf: receipt, encoding: .utf8)) == pinned.sha256 && FileManager.default.fileExists(atPath: file.path)
    }

    static func containsSpeech(_ samples: ArraySlice<Float>) -> Bool? {
        box.withLockUnchecked { box -> Bool? in
            guard let session = session(box) else { return nil }
            do {
                return try !session.run(Array(samples), options: options).segments.isEmpty
            } catch {
                log.error("The speech detector didn't run: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    static func prepare() {
        DispatchQueue.global(qos: .utility).async { box.withLockUnchecked { _ = session($0) } }
    }

    static func unload() {
        box.withLockUnchecked { $0.state = .unloaded }
    }

    private static func session(_ box: Box) -> VadSession? {
        if case .unloaded = box.state {
            guard isInstalled else {
                download(box)
                return nil
            }
            do {
                let model = try Model(path: file.path, options: ModelOptions(backend: .cpu))
                box.state = .loaded(model, try model.vadSession())
            } catch {
                log.error("The speech detector didn't load: \(error.localizedDescription, privacy: .public)")
                box.state = .failed
            }
        }
        if case .loaded(_, let session) = box.state { return session }
        return nil
    }

    private static func download(_ box: Box) {
        guard !box.downloading else { return }
        box.downloading = true
        Task.detached(priority: .utility) {
            do {
                try await ModelDownload.fetch(pinned, to: file) { _ in }
                try pinned.sha256.write(to: receipt, atomically: true, encoding: .utf8)
                log.info("The speech detector is ready")
            } catch {
                log.error("The speech detector didn't download: \(error.localizedDescription, privacy: .public)")
            }
            self.box.withLockUnchecked { $0.downloading = false }
        }
    }
}

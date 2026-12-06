@testable import Capture
import Foundation
import Testing

struct ScreenshotWatchTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "shots-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let found = Found()
    private let recordings = Found()

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func watch() -> ScreenshotWatch {
        ScreenshotWatch(after: 0.05, onRecording: { [recordings] in recordings.add($0) }, onScreenshot: { [found] in found.add($0) })
    }

    @Test func screenshotsAlreadyThereAreLeftAlone() async throws {
        try Sample.screenshot("Screenshot before.png", in: folder)
        let watch = watch()
        await watch.follow(folder)
        await watch.look(in: folder)
        #expect(found.names.isEmpty)
    }

    @Test func aNewScreenshotIsFoundOnce() async throws {
        let watch = watch()
        await watch.follow(folder)
        try Sample.screenshot("Screenshot new.png", in: folder)
        await watch.look(in: folder)
        await watch.look(in: folder)
        #expect(found.names == ["Screenshot new.png"])
    }

    @Test func aNewRecordingIsFoundOnceAlongsideAScreenshot() async throws {
        let watch = watch()
        await watch.follow(folder)
        let writing = folder.appending(path: ".Screen Recording.mov")
        try Data([0, 0, 0, 20]).write(to: writing)
        _ = Data([1]).withUnsafeBytes { setxattr(writing.path, "com.apple.metadata:kMDItemIsScreenRecording", $0.baseAddress, 1, 0, 0) }
        await watch.look(in: folder)
        #expect(recordings.names.isEmpty)
        try FileManager.default.moveItem(at: writing, to: folder.appending(path: "Screen Recording.mov"))
        try Sample.screenshot("Screenshot new.png", in: folder)
        await watch.look(in: folder)
        await watch.look(in: folder)
        #expect(recordings.names == ["Screen Recording.mov"])
        #expect(found.names == ["Screenshot new.png"])
    }

    @Test func otherFilesAreNotScreenshots() async throws {
        let watch = watch()
        await watch.follow(folder)
        try Sample.png("photo.png", nil, in: folder)
        try Sample.text("notes.txt", "hi", in: folder)
        await watch.look(in: folder)
        #expect(found.names.isEmpty)
    }

    @Test func theFolderIsWatchedForReal() async throws {
        let watch = watch()
        await watch.follow(folder)
        try Sample.screenshot("Screenshot live.png", in: folder)
        for _ in 0 ..< 40 where found.names.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(found.names == ["Screenshot live.png"])
    }

    @Test func followsTheFolderWhenItChanges() async throws {
        let other = folder.appending(path: "Screenshots", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let watch = watch()
        await watch.follow(folder)
        await watch.follow(other)
        #expect(await watch.folder == other)
        try Sample.screenshot("Screenshot in the old folder.png", in: folder)
        await watch.look(in: folder)
        try Sample.screenshot("Screenshot in the new folder.png", in: other)
        await watch.look(in: other)
        #expect(found.names == ["Screenshot in the new folder.png"])
    }

    @Test func followingTheSameFolderAgainKeepsWhatItKnows() async throws {
        let watch = watch()
        await watch.follow(folder)
        try Sample.screenshot("Screenshot new.png", in: folder)
        await watch.follow(folder)
        await watch.look(in: folder)
        #expect(found.names == ["Screenshot new.png"])
    }

    @Test func aFolderThatCantBeWatchedIsQuiet() async throws {
        let watch = watch()
        await watch.follow(folder.appending(path: "gone"))
        await watch.look(in: folder.appending(path: "gone"))
        #expect(found.names.isEmpty)
    }
}

final class Found: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func add(_ url: URL) { lock.withLock { urls.append(url) } }
    var names: [String] { lock.withLock { urls.map(\.lastPathComponent) } }
}

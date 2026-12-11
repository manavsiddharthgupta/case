import CaseCore
import Foundation
import Synchronization

// Runs the WhatsApp helper that ships inside Case.app and passes on what it says. Stopping it closes the helper's
// input, which makes it quit; if it hasn't after a few seconds it's asked to end, and then made to.
public final class WhatsAppHelper: Sendable {
    public enum Update: Equatable, Sendable {
        case event(WhatsAppEvent)
        case stopped(status: Int32)
    }

    public let updates: AsyncStream<Update>
    private let process: Process
    private let input: FileHandle
    private let inputClosed = Mutex(false)

    public static var bundled: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/case-whatsapp") }

    public static var hasSession: Bool { hasSession(in: Paths.whatsApp) }

    // The helper keeps a session file only while WhatsApp is linked.
    public static func hasSession(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: sessionFile).path)
    }

    // For when the helper can't be asked to unlink: the login is deleted here, so nothing reconnects.
    public static func forgetSession(in folder: URL = Paths.whatsApp) {
        for name in [sessionFile, sessionFile + "-wal", sessionFile + "-shm"] {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    private static let sessionFile = "session.sqlite"

    public init(executable: URL = bundled, folder: URL = Paths.whatsApp) throws {
        Self.ignoreBrokenPipes
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = ["--data", folder.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let (updates, continuation) = AsyncStream.makeStream(of: Update.self)
        let ending = Ending(continuation)
        let lines = Mutex(LineBuffer())
        // Reading and waiting happen on their own queues, never on Swift's shared threads, so a quiet helper can't hold one.
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                let last = lines.withLock { $0.rest() }
                last.compactMap(WhatsAppEvent.init(line:)).forEach { continuation.yield(.event($0)) }
                ending.outputClosed()
                return
            }
            let complete = lines.withLock { $0.append(data) }
            complete.compactMap(WhatsAppEvent.init(line:)).forEach { continuation.yield(.event($0)) }
        }
        process.terminationHandler = { ending.exited($0.terminationStatus) }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        self.process = process
        self.input = input.fileHandleForWriting
        self.updates = updates
    }

    public var isRunning: Bool { process.isRunning }

    // Writing and closing share a lock, so nothing is ever written to the helper after it was told to stop.
    public func send(_ command: WhatsAppCommand) {
        inputClosed.withLock { closed in
            guard !closed, process.isRunning else { return }
            try? input.write(contentsOf: Data((command.line + "\n").utf8))
        }
    }

    public func stop(waiting: Duration = .seconds(5)) {
        inputClosed.withLock { closed in
            guard !closed else { return }
            closed = true
            try? input.close()
        }
        let process = process
        Task.detached {
            try? await Task.sleep(for: waiting)
            guard process.isRunning else { return }
            process.terminate()
            try? await Task.sleep(for: waiting)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    // Writing to a helper that just quit must fail quietly instead of ending Case.
    private static let ignoreBrokenPipes: Void = { signal(SIGPIPE, SIG_IGN) }()
}

// Says the helper stopped only once both its output has ended and it has exited, so no line is lost after it.
private final class Ending: Sendable {
    private let continuation: AsyncStream<WhatsAppHelper.Update>.Continuation
    private let state = Mutex<(closed: Bool, status: Int32?)>((false, nil))

    init(_ continuation: AsyncStream<WhatsAppHelper.Update>.Continuation) {
        self.continuation = continuation
    }

    func outputClosed() { finish { $0.closed = true } }
    func exited(_ status: Int32) { finish { $0.status = status } }

    private func finish(_ change: (inout (closed: Bool, status: Int32?)) -> Void) {
        let status = state.withLock { state -> Int32? in
            change(&state)
            return state.closed ? state.status : nil
        }
        guard let status else { return }
        continuation.yield(.stopped(status: status))
        continuation.finish()
    }
}

// Splits what the helper writes into lines, keeping a line that hasn't ended yet for the next read.
struct LineBuffer {
    private var pending = Data()

    mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
            pending = Data(pending[pending.index(after: end)...])
        }
        return lines
    }

    mutating func rest() -> [String] {
        defer { pending = Data() }
        return pending.isEmpty ? [] : [String(decoding: pending, as: UTF8.self)]
    }
}

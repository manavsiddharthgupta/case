import CryptoKit
import Foundation

nonisolated struct PinnedFile: Sendable {
    let url: URL
    let bytes: Int64
    let sha256: String
}

nonisolated enum ModelDownload {
    enum Failure: LocalizedError {
        case status(Int)
        case size(got: Int64, expected: Int64)
        case checksum

        var errorDescription: String? {
            switch self {
            case .status(let code): "The download failed (HTTP \(code))."
            case .size(let got, let expected): "Downloaded \(got) bytes, expected \(expected)."
            case .checksum: "The download didn't match its checksum."
            }
        }
    }

    private static let chunk = 1 << 20

    static func fetch(_ file: PinnedFile, to destination: URL, progress: @Sendable (Double) -> Void) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = destination.appendingPathExtension("partial")
        if !manager.fileExists(atPath: partial.path) { manager.createFile(atPath: partial.path, contents: nil) }

        var written = (try? manager.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? 0
        if written > file.bytes { written = 0 }
        if written < file.bytes {
            written = try await append(file, to: partial, from: written, progress: progress)
        }
        guard written == file.bytes else { throw Failure.size(got: written, expected: file.bytes) }
        guard try sha256(of: partial) == file.sha256 else {
            try? manager.removeItem(at: partial)
            throw Failure.checksum
        }
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: partial, to: destination)
        progress(1)
    }

    private static func append(_ file: PinnedFile, to partial: URL, from offset: Int64,
                               progress: @Sendable (Double) -> Void) async throws -> Int64 {
        var request = URLRequest(url: file.url)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else { throw Failure.status(status) }

        var written = status == 206 ? offset : 0
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(written))
        try handle.seekToEnd()

        var buffer = Data(capacity: chunk)
        func flush() throws {
            try handle.write(contentsOf: buffer)
            written += Int64(buffer.count)
            buffer.removeAll(keepingCapacity: true)
            progress(Double(written) / Double(file.bytes))
        }
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count == chunk { try flush() }
        }
        try flush()
        return written
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty { hasher.update(data: data) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

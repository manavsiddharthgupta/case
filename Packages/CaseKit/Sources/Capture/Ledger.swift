import Foundation

struct Ledger: Codable {
    enum Outcome: Codable, Equatable {
        case saved(notes: [String])
        case nothing
        case undone
        case locked
        case unreadable
        case failed(tries: Int)

        var isSettled: Bool {
            switch self {
            case .failed(let tries): tries >= Ledger.mostTries
            default: true
            }
        }
    }

    static let mostTries = 5

    var since: Date
    var files: [String: Outcome] = [:]
    var pausedSince: Date?
    var pauses: [DateInterval]?

    func wasPaused(at arrived: Date) -> Bool {
        if let pausedSince, arrived >= pausedSince { return true }
        return pauses?.contains { $0.contains(arrived) } == true
    }
}

struct LedgerFile {
    let url: URL?

    func load(now: Date) -> Ledger {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger(since: now)
    }

    func save(_ ledger: Ledger) {
        guard let url, let data = try? JSONEncoder().encode(ledger) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

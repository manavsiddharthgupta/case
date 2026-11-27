import CaseCore
import Foundation

/// The smart reminders waiting in Case, and the rules for when each goes off. It only decides; the app
/// feeds it app switches and regular checks, and shows what comes back.
public actor ReminderBook {
    public typealias RepliedCheck = @Sendable (_ address: String, _ since: Date) async -> Bool?
    public typealias DownloadsList = @Sendable () -> [ArrivedFile]

    public enum Failure: LocalizedError {
        case inThePast
        case nothingToWatch

        public var errorDescription: String? {
            switch self {
            case .inThePast: "That time has already passed."
            case .nothingToWatch: "Say which words the file name will have."
            }
        }
    }

    public static let snoozeLength: TimeInterval = 10 * 60
    public static let longestWait: TimeInterval = 30 * 24 * 60 * 60
    public static let morningHour = 9
    /// An alert this late says when it was due, like after the Mac slept through it.
    private static let lateAfter: TimeInterval = 2 * 60

    private struct Saved: Codable {
        var reminders: [SmartReminder] = []
        var lastMorning: String?
    }

    public nonisolated let calendar: Calendar
    private let file: URL?
    private let now: @Sendable () -> Date
    private let hasReplied: RepliedCheck
    private let downloads: DownloadsList
    private var saved: Saved

    /// A nil file keeps everything in memory, for tests. A file that can't be read starts empty.
    public init(file: URL? = Paths.reminders, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { .now },
                hasReplied: @escaping RepliedCheck, downloads: @escaping DownloadsList) {
        self.file = file
        self.calendar = calendar
        self.now = now
        self.hasReplied = hasReplied
        self.downloads = downloads
        saved = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    public var reminders: [SmartReminder] { saved.reminders }

    // MARK: Changing

    @discardableResult
    public func add(_ text: String, when trigger: SmartReminder.Trigger) throws -> SmartReminder {
        switch trigger {
        case .noReply(_, _, let at) where at <= now(): throw Failure.inThePast
        case .fileArrives(let phrases) where !phrases.contains(where: { $0.contains { $0.isLetter || $0.isNumber } }):
            throw Failure.nothingToWatch
        default: break
        }
        let reminder = SmartReminder(id: "case-" + UUID().uuidString.lowercased().prefix(6), text: text, trigger: trigger, created: now())
        saved.reminders.append(reminder)
        save()
        return reminder
    }

    /// Takes a reminder out, whether it's waiting or showing. Done on a card does the same.
    @discardableResult
    public func remove(_ id: String) -> SmartReminder? {
        guard let index = saved.reminders.firstIndex(where: { $0.id == id }) else { return nil }
        defer { save() }
        return saved.reminders.remove(at: index)
    }

    public func snooze(_ id: String) {
        guard let index = saved.reminders.firstIndex(where: { $0.id == id }) else { return }
        saved.reminders[index].state = .snoozed(until: now() + Self.snoozeLength)
        save()
    }

    // MARK: Going off

    /// What should show now. Each one is marked shown before anything is awaited, so checks that overlap
    /// (a timer, waking up, an app switch) can never show the same reminder twice.
    public func check() async -> [ReminderAlert] {
        let now = now()
        saved.reminders.removeAll { $0.state == .waiting && now >= $0.created + Self.longestWait }
        var alerts: [ReminderAlert] = []
        var files: [ArrivedFile]?
        var awaitingReply: [(id: String, name: String, address: String, since: Date, due: Date)] = []

        for (index, reminder) in saved.reminders.enumerated() {
            switch (reminder.state, reminder.trigger) {
            case (.snoozed(let until), _) where until <= now:
                alerts.append(show(index, late(until, now) ?? "Snoozed"))
            case (.waiting, .at(let due, let detail)) where due <= now:
                alerts.append(show(index, (late(due, now).map { $0 + " · " } ?? "") + detail))
            case (.waiting, .fileArrives(let phrases)):
                files = files ?? downloads()
                let arrived = files?.first { $0.isFinished && $0.created > reminder.created && phrases.contains(where: $0.matches) }
                if let arrived { alerts.append(show(index, "\(arrived.name) arrived in Downloads")) }
            case (.waiting, .noReply(let name, let address, let due)) where due <= now:
                saved.reminders[index].state = .shown(detail: "\(name) may not have replied")
                awaitingReply.append((reminder.id, name, address, reminder.created, due))
            default:
                break
            }
        }
        save()

        for waiting in awaitingReply {
            let replied = await hasReplied(waiting.address, waiting.since)
            // It may have been taken out while Messages was being checked.
            guard let index = saved.reminders.firstIndex(where: { $0.id == waiting.id }) else { continue }
            if replied == true {
                saved.reminders.remove(at: index)
            } else {
                let why = replied == nil ? "Case couldn't check Messages" : "\(waiting.name) hasn't replied"
                alerts.append(show(index, (late(waiting.due, now).map { $0 + " · " } ?? "") + why))
            }
        }
        if !awaitingReply.isEmpty { save() }
        return alerts
    }

    public func appOpened(_ bundleID: String) -> [ReminderAlert] {
        var alerts: [ReminderAlert] = []
        for (index, reminder) in saved.reminders.enumerated() {
            guard reminder.state == .waiting, case .appOpens(bundleID, let name) = reminder.trigger else { continue }
            alerts.append(show(index, "You opened \(name)"))
        }
        if !alerts.isEmpty { save() }
        return alerts
    }

    /// Reminders that were showing when Case last quit, to show again.
    public func unfinished() -> [ReminderAlert] {
        saved.reminders.compactMap { reminder in
            guard case .shown(let detail) = reminder.state else { return nil }
            return ReminderAlert(id: reminder.id, text: reminder.text, detail: detail)
        }
    }

    private func show(_ index: Int, _ detail: String) -> ReminderAlert {
        saved.reminders[index].state = .shown(detail: detail)
        let reminder = saved.reminders[index]
        return ReminderAlert(id: reminder.id, text: reminder.text, detail: detail)
    }

    /// "Missed at 9:00 PM", or "Missed at Fri 9:00 PM" from an earlier day. Nil when it's on time.
    private func late(_ due: Date, _ now: Date) -> String? {
        guard now.timeIntervalSince(due) > Self.lateAfter else { return nil }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        if !calendar.isDate(due, inSameDayAs: now) { style = style.weekday(.abbreviated) }
        style.timeZone = calendar.timeZone
        return "Missed at \(due.formatted(style))"
    }

    // MARK: Morning

    /// True the first time it's asked on a day from 9 am, then false until tomorrow, even after a restart.
    /// Asking and marking are one step, so a check on wake and the timer can't both get the morning.
    public func startMorning() -> Bool {
        let now = now()
        let nine = calendar.date(bySettingHour: Self.morningHour, minute: 0, second: 0, of: now)!
        guard now >= nine, saved.lastMorning != dayKey(now) else { return false }
        saved.lastMorning = dayKey(now)
        save()
        return true
    }

    private func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // MARK: Saving

    private func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(saved).write(to: file, options: .atomic)
    }
}

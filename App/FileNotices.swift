import Capture
import CaseCore
import Foundation
import NotchUI

/// Puts what Capture did into the notch, through a `NoticeBoard`: only when the notch is free, and for as long
/// as each notice should stay. Pointing at a notice keeps it open.
final class FileNotices {
    private let model: NotchModel
    private let isFree: () -> Bool
    private let isPointedAt: () -> Bool
    private var board = NoticeBoard()
    private var capturer: Capturer?
    private var closing: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    init(model: NotchModel, isFree: @escaping () -> Bool, isPointedAt: @escaping () -> Bool) {
        self.model = model
        self.isFree = isFree
        self.isPointedAt = isPointedAt
        model.onNoticeUndo = { [weak self] in self?.undo() }
    }

    func start(_ capturer: Capturer) async {
        self.capturer = capturer
        await capturer.onEvent { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    func handle(_ event: Capturer.Event) {
        switch event {
        case .saved(let saved):
            ActivityLog.record("file saved", ["label": .string(saved.label)])
            board.saved(NoticeBoard.SavedFile(file: saved.file, title: saved.title, label: saved.label, amount: saved.amount, arrived: saved.arrived))
        case .locked(let name):
            ActivityLog.record("file locked", [:])
            board.locked(name)
        }
        refresh()
    }

    /// Esc on a notice closes it; what was saved stays saved.
    func escape() -> Bool {
        guard case .notice = model.mode else { return false }
        close()
        return true
    }

    /// The user started typing or talking over a notice: it closes, and what's waiting comes out later.
    func stepAside() {
        guard case .notice = model.mode else { return }
        closing?.cancel()
        board.close()
        model.mode = .resting
        waitForFreeNotch()
    }

    // MARK: Showing

    private func refresh() {
        if board.isShowing {
            show()
        } else if board.showNext(isFree: isFree()) {
            show()
        } else {
            waitForFreeNotch()
        }
    }

    private func show() {
        guard let notice = board.notice() else { return }
        ActivityLog.record("notice shown", ["style": .string("\(notice.style)")])
        model.mode = .notice(notice)
        closing?.cancel()
        guard let lifetime = board.lifetime else { return }
        closing = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            while let self, !Task.isCancelled, self.isPointedAt() {
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    private func close() {
        closing?.cancel()
        board.close()
        if case .notice = model.mode { model.mode = .resting }
        refresh()
    }

    /// Notices held back while the notch was busy come out once it's free.
    private func waitForFreeNotch() {
        guard waiting == nil, !board.isEmpty else { return }
        waiting = Task { [weak self] in
            while let self, !Task.isCancelled, !self.board.isShowing, !self.board.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                if self.board.showNext(isFree: self.isFree()) { self.show() }
            }
            self?.waiting = nil
        }
    }

    // MARK: Undo

    private func undo() {
        let files = board.undo()
        show()
        Task { [capturer] in await capturer?.undo(files) }
    }
}

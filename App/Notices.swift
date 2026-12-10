import AppKit
import CaseCore
import Foundation
import NotchUI

final class Notices {
    private let model: NotchModel
    private let isFree: () -> Bool
    private let isPointedAt: () -> Bool
    private var board = NoticeBoard()
    private var closing: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    init(model: NotchModel, isFree: @escaping () -> Bool, isPointedAt: @escaping () -> Bool) {
        self.model = model
        self.isFree = isFree
        self.isPointedAt = isPointedAt
    }

    func screenshot(_ shot: NoticeBoard.Screenshot) {
        ActivityLog.record("screenshot on clipboard", ["copied": .bool(shot.copiedByCase)])
        board.screenshot(shot)
        refresh()
    }

    func recording(_ recording: NoticeBoard.Recording) {
        ActivityLog.record("screen recording saved", ["seconds": .number(Double(recording.seconds))])
        board.recording(recording)
        refresh()
    }

    func clipboardChanged(to count: Int) {
        if board.clipboardChanged(to: count) { hide() }
    }

    func escape() -> Bool {
        guard case .notice = model.mode else { return false }
        close()
        return true
    }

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
        } else if showNext() {
            show()
        } else {
            waitForFreeNotch()
        }
    }

    private func showNext() -> Bool {
        _ = board.clipboardChanged(to: NSPasteboard.general.changeCount)
        return board.showNext(isFree: isFree())
    }

    private func show() {
        guard let notice = board.notice(), model.mode != .notice(notice) else { return }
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
        board.close()
        hide()
    }

    private func hide() {
        closing?.cancel()
        if case .notice = model.mode { model.mode = .resting }
        refresh()
    }

    private func waitForFreeNotch() {
        guard waiting == nil, !board.isEmpty else { return }
        waiting = Task { [weak self] in
            while let self, !Task.isCancelled, !self.board.isShowing, !self.board.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                if self.showNext() { self.show() }
            }
            self?.waiting = nil
        }
    }
}

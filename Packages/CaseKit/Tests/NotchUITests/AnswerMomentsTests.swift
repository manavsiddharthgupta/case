import CaseCore
import Foundation
@testable import NotchUI
import Testing

struct AnswerPieceTests {
    private let pay = Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout")
    private let sent = SentMessage(app: "WhatsApp", chat: "mom@s.whatsapp.net", to: "Mom", text: "On my way")

    private func texts(_ pieces: [AnswerPiece]) -> [String] {
        pieces.map { piece in
            switch piece {
            case .text(let text, _): text
            case .moment(let moment): moment.isWaiting ? "[waiting]" : "[\(moment.after)]"
            }
        }
    }

    @Test func anAnswerWithNothingInItIsJustItsText() {
        #expect(texts(AnswerPiece.pieces(of: "Hello", around: [])) == ["Hello"])
        #expect(AnswerPiece.pieces(of: "", around: []).isEmpty)
    }

    @Test func aMomentCutsTheAnswerWhereItHappened() {
        let moment = Exchange.Moment(after: 6, .sent(sent))
        #expect(texts(AnswerPiece.pieces(of: "First.Then.", around: [moment])) == ["First.", "[6]", "Then."])
        #expect(texts(AnswerPiece.pieces(of: "First.", around: [moment])) == ["First.", "[6]"], "at the end")
        #expect(texts(AnswerPiece.pieces(of: "Then.", around: [Exchange.Moment(after: 0, .sent(sent))])) == ["[0]", "Then."], "at the start")
    }

    @Test func momentsKeepTheirOrderEvenWhenTheyShareAPlace() {
        let one = Exchange.Moment(after: 3, .approval(pay, .allowed)), two = Exchange.Moment(after: 3, .sent(sent))
        let later = Exchange.Moment(after: 5, .approval(pay, .cancelled))
        let pieces = AnswerPiece.pieces(of: "abcdefg", around: [later, one, two])
        #expect(texts(pieces) == ["abc", "[3]", "[3]", "de", "[5]", "fg"])
        #expect(pieces.compactMap { if case .moment(let moment) = $0 { moment.id } else { nil } } == [one.id, two.id, later.id])
    }

    @Test func aPlacePastTheEndOrBeforeTheStartIsKeptInside() {
        #expect(texts(AnswerPiece.pieces(of: "Short", around: [Exchange.Moment(after: 500, .sent(sent))])) == ["Short", "[500]"])
        #expect(texts(AnswerPiece.pieces(of: "Short", around: [Exchange.Moment(after: -3, .sent(sent))])) == ["[-3]", "Short"])
    }

    @Test func emojiAndHindiAreCutBetweenLettersNotInsideThem() {
        let answer = "नमस्ते 🙏🏽 done"
        let pieces = AnswerPiece.pieces(of: answer, around: [Exchange.Moment(after: 8, .sent(sent))])
        #expect(texts(pieces).joined().replacing("[8]", with: "") == answer)
    }

    @Test func everyPieceHasItsOwnID() {
        let moments = (0..<50).map { Exchange.Moment(after: $0 * 3, .sent(sent)) }
        let pieces = AnswerPiece.pieces(of: String(repeating: "abc", count: 60), around: moments)
        #expect(Set(pieces.map(\.id)).count == pieces.count)
    }
}

struct ExchangeMomentTests {
    private let pay = Confirmation(title: "Pay", detail: nil)

    @Test func aMomentIsPlacedWhereTheAnswerHasGotTo() {
        var exchange = Exchange(question: "order it")
        exchange.answer = "Going to checkout."
        let id = exchange.add(.approval(pay, .waiting))
        #expect(exchange.moments.first?.after == 18 && exchange.waitingApproval?.id == id)
        exchange.answer += " Ordered."
        #expect(exchange.moments.first?.after == 18, "it stays where it happened")
    }

    @Test func anApprovalIsSettledOnce() {
        var exchange = Exchange(question: "order it")
        let id = exchange.add(.approval(pay, .waiting))
        exchange.settle(id, allowed: true)
        #expect(exchange.moments.first?.kind == .approval(pay, .allowed) && exchange.waitingApproval == nil)
        exchange.settle(id, allowed: false)
        #expect(exchange.moments.first?.kind == .approval(pay, .allowed), "answered already")
        exchange.settle(UUID(), allowed: true)
        let sent = exchange.add(.sent(SentMessage(app: "WhatsApp", chat: "c", to: "Mom", text: "hi")))
        exchange.settle(sent, allowed: false)
        #expect(exchange.moments.last?.kind == .sent(SentMessage(app: "WhatsApp", chat: "c", to: "Mom", text: "hi")), "only approvals are settled")
    }

    @Test func aSavedTurnBringsItsApprovalsBack() {
        var turn = ChatLog.Turn(id: "t", question: "order it", asked: .now, answer: "Ordered.", status: .done)
        turn.approvals = [ChatLog.Approval(pay, allowed: true, after: 3), ChatLog.Approval(pay, allowed: false, after: 8)]
        let exchange = Exchange(turn)
        #expect(exchange.moments.map(\.kind) == [.approval(pay, .allowed), .approval(pay, .cancelled)])
        #expect(exchange.moments.map(\.after) == [3, 8] && exchange.waitingApproval == nil)
    }
}

@MainActor
struct ApprovalInAnswerTests {
    private let model = NotchModel()
    private let pay = Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout")

    private func answering(_ answer: String = "Going to checkout.") -> UUID {
        var exchange = Exchange(question: "order it")
        exchange.answer = answer
        model.exchanges = [exchange]
        return exchange.id
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private var kinds: [Exchange.Moment.Kind] { model.exchanges.first?.moments.map(\.kind) ?? [] }

    @Test func itWaitsInTheAnswerThenStaysAsALine() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering()
        let asking = Task { await confirmations.ask(pay, inAnswer: id, of: model) }
        await until { confirmations.current != nil }
        #expect(kinds == [.approval(pay, .waiting)])
        confirmations.answer(true)
        let (allowed, after) = await asking.value
        #expect(allowed && after == 18 && kinds == [.approval(pay, .allowed)])
    }

    @Test func everyWayOfSayingNoLeavesACancelledLine() async {
        let ways: [(String, @MainActor (Confirmations, Task<(allowed: Bool, after: Int?), Never>) -> Void)] = [
            ("Cancel", { confirmations, _ in confirmations.answer(false) }),
            ("spoken no", { confirmations, _ in confirmations.answer(spoken: "no, don't") }),
            ("a new question", { confirmations, _ in confirmations.denyAll() }),
            ("Esc stopping the answer", { _, asking in asking.cancel() }),
        ]
        for (way, say) in ways {
            let confirmations = Confirmations(returnDelay: .zero)
            let id = answering()
            let asking = Task { await confirmations.ask(pay, inAnswer: id, of: model) }
            await until { confirmations.current != nil }
            say(confirmations, asking)
            let (allowed, _) = await asking.value
            #expect(!allowed && kinds == [.approval(pay, .cancelled)], "\(way)")
        }
    }

    @Test func noAnswerInTimeIsCancelled() async {
        let confirmations = Confirmations(timeout: .milliseconds(60), returnDelay: .zero)
        let (allowed, _) = await confirmations.ask(pay, inAnswer: answering(), of: model)
        #expect(!allowed && kinds == [.approval(pay, .cancelled)])
    }

    @Test func twoInARowEachGetTheirOwnPlace() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering("Found it.")
        let first = Task { await confirmations.ask(pay, inAnswer: id, of: model) }
        await until { confirmations.current != nil }
        confirmations.answer(true)
        _ = await first.value
        model.exchanges[0].answer += " Now deleting the old one."
        let delete = Confirmation(title: "Delete")
        let second = Task { await confirmations.ask(delete, inAnswer: id, of: model) }
        await until { confirmations.current == delete }
        #expect(model.exchanges[0].waitingApproval?.kind == .approval(delete, .waiting))
        confirmations.answer(false)
        _ = await second.value
        #expect(kinds == [.approval(pay, .allowed), .approval(delete, .cancelled)])
        #expect(model.exchanges[0].moments.map(\.after) == [9, 35])
    }

    @Test func twoAskedAtOnceGetButtonsOneAtATimeInOrder() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering()
        let delete = Confirmation(title: "Delete")
        let first = Task { await confirmations.ask(pay, inAnswer: id, of: model) }
        await until { confirmations.current == pay }
        let second = Task { await confirmations.ask(delete, inAnswer: id, of: model) }
        await until { model.exchanges[0].moments.count == 2 }
        let prompt = ApprovalPrompt(acceptsReturn: true) { _ in }
        func prompted() -> [Bool] {
            model.exchanges[0].moments.map { AnswerView.prompt(prompt, for: $0, in: model.exchanges[0]) != nil }
        }
        #expect(prompted() == [true, false], "Allow on the card shown answers what Case is asking now")
        confirmations.answer(true)
        #expect(await first.value.allowed)
        await until { confirmations.current == delete }
        #expect(prompted() == [false, true])
        confirmations.answer(false)
        #expect(await second.value.allowed == false)
        #expect(kinds == [.approval(pay, .allowed), .approval(delete, .cancelled)])
    }

    @Test func aChatClosedWhileWaitingStillGetsItsAnswer() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering()
        let asking = Task { await confirmations.ask(pay, inAnswer: id, of: model) }
        await until { confirmations.current != nil }
        model.exchanges = []
        confirmations.answer(true)
        let (allowed, after) = await asking.value
        #expect(allowed && after == nil, "nothing to show it in or log it against")
    }

    @Test func withNoSuchAnswerItIsStillAsked() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let asking = Task { await confirmations.ask(pay, inAnswer: UUID(), of: model) }
        await until { confirmations.current != nil }
        confirmations.answer(true)
        let (allowed, after) = await asking.value
        #expect(allowed && after == nil && model.exchanges.isEmpty)
    }
}

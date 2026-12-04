import XCTest
@testable import Filchr

final class AlertTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func alert(_ id: String, _ type: AlertType, since: TimeInterval = 0, expires: TimeInterval? = nil) -> Alert {
        Alert(id: id, module: .agents, type: type, state: state(for: type), title: id, wing: WingSummary(glyph: "x"),
              since: t0.addingTimeInterval(since), expiresAt: expires.map { t0.addingTimeInterval($0) })
    }

    private func state(for type: AlertType) -> UIState? {
        switch type { case .approval: return .needsYou; case .error: return .error; case .done: return .done; case .meeting, .music, .usage: return nil }
    }

    func testWingTextNeverExceedsThreeCharacters() {
        XCTAssertEqual(WingSummary(glyph: "g", text: "12 min").text, "12 ")
        XCTAssertEqual(WingSummary(glyph: "g", text: "62%").text, "62%")
        XCTAssertEqual(WingSummary(glyph: "g").text, "")
    }

    func testApprovalIsAlwaysFirstEvenIfTheOrderMovesOrOmitsIt() {
        XCTAssertEqual(AlertPriority([.music, .done, .approval]).order.first, .approval)
        XCTAssertEqual(AlertPriority([.music]).order.first, .approval)
        XCTAssertEqual(AlertPriority([]).order, AlertPriority.standardOrder)
        XCTAssertEqual(Set(AlertPriority([.music, .music]).order), Set(AlertType.allCases), "tipos que faltam entram no fim, sem repetir")
        XCTAssertEqual(AlertPriority([.music, .done]).order.count, AlertType.allCases.count)
    }

    func testHigherPriorityTypeTakesTheWing() {
        let sel = AlertArbiter.select([alert("m", .music), alert("e", .error), alert("a", .approval)], now: t0)
        XCTAssertEqual(sel.primary?.id, "a")
        XCTAssertEqual(sel.others.map(\.id), ["e", "m"])
        XCTAssertEqual(sel.overflow, 1, "só o erro conta no +N; a música é informação de fundo")
    }

    func testCustomOrderChangesTheWinnerButNotApproval() {
        let order = AlertPriority([.music, .meeting, .error])
        XCTAssertEqual(AlertArbiter.select([alert("e", .error), alert("m", .music)], priority: order, now: t0).primary?.id, "m")
        XCTAssertEqual(AlertArbiter.select([alert("m", .music), alert("a", .approval)], priority: order, now: t0).primary?.id, "a")
    }

    func testApprovalsFollowTheQueueOldestFirstOthersNewestFirst() {
        let appr = AlertArbiter.select([alert("novo", .approval, since: 10), alert("velho", .approval, since: 1)], now: t0)
        XCTAssertEqual(appr.primary?.id, "velho", "fila: o primeiro a chegar é o primeiro a ser decidido")
        let done = AlertArbiter.select([alert("antigo", .done, since: 1), alert("recente", .done, since: 10)], now: t0)
        XCTAssertEqual(done.primary?.id, "recente")
    }

    func testExpiredAlertsAreDropped() {
        let sel = AlertArbiter.select([alert("vencido", .approval, expires: 5), alert("ok", .music)], now: t0.addingTimeInterval(10))
        XCTAssertEqual(sel.primary?.id, "ok")
        XCTAssertEqual(sel.overflow, 0)
    }

    func testBackgroundInformationNeverCountsAsOverflow() {
        let sel = AlertArbiter.select([alert("mu", .music), alert("us", .usage), alert("re", .meeting), alert("do", .done)], now: t0)
        XCTAssertEqual(sel.primary?.id, "re")
        XCTAssertEqual(sel.others.count, 3, "continuam na lista completa")
        XCTAssertEqual(sel.overflow, 1, "a reunião é a principal; dos que ficaram, só o concluído importa (música e uso normal não)")
        let hot = Alert(id: "u", module: .agents, type: .usage, state: .error, title: "u", wing: WingSummary(glyph: "x"), since: t0)
        XCTAssertTrue(hot.isNoteworthy, "uso acima do limiar de aviso conta")
    }

    func testNoAlertsMeansNoPrimary() {
        XCTAssertNil(AlertArbiter.select([], now: t0).primary)
    }

    func testTieBreakIsDeterministic() {
        let a = AlertArbiter.select([alert("b", .done), alert("a", .done)], now: t0)
        let b = AlertArbiter.select([alert("a", .done), alert("b", .done)], now: t0)
        XCTAssertEqual(a, b)
    }

    func testQueueLabel() { XCTAssertEqual(AlertQueue(position: 1, total: 2).label, "1 de 2") }
}

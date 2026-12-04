import XCTest
import SwiftUI
@testable import Filchr

@MainActor
final class UnseenCompletionTests: XCTestCase {
    private func s(_ id: String, _ st: AgentStatus, at: Date = .now) -> AgentSession {
        AgentSession(id: id, project: id, status: st, startedAt: at, updatedAt: at)
    }

    func testFinishingWorkMarksItUnseen() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .working))); XCTAssertEqual(store.unseenCount, 0)
        store.apply(.upsert(s("a", .done))); XCTAssertEqual(store.unseenCount, 1); XCTAssertTrue(store.sessions[0].isUnseenDone)
        store.apply(.upsert(s("a", .done)));  XCTAssertEqual(store.unseenCount, 1, "outro Stop da mesma sessão: continua como estava")
    }

    func testRecoveredDoneSessionsAreConsideredSeen() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .done)))       // chegou já concluída (ex.: reconstruída ao abrir o app)
        XCTAssertEqual(store.unseenCount, 0)
    }

    func testNewActivityClearsIt() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .working))); store.apply(.upsert(s("a", .done)))
        store.apply(.upsert(s("a", .working))); XCTAssertEqual(store.unseenCount, 0)
    }

    func testOpeningTheConversationMarksItSeen() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .working))); store.apply(.upsert(s("a", .done)))
        store.open("a"); XCTAssertEqual(store.unseenCount, 0)
    }

    func testFinishingWhileYouWatchItsConversationIsNotUnseen() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .working))); store.open("a")
        store.apply(.upsert(s("a", .done))); XCTAssertEqual(store.unseenCount, 0, "você estava olhando")
    }

    func testMarkSeenAndMarkAll() {
        let store = SessionStore(provider: FakeProvider())
        for id in ["a", "b", "c"] { store.apply(.upsert(s(id, .working))); store.apply(.upsert(s(id, .done))) }
        store.markSeen("a"); XCTAssertEqual(store.unseenCount, 2)
        store.markAllSeen(); XCTAssertEqual(store.unseenCount, 0)
    }

    func testHighlightExpiresAfterTenMinutes() {
        let store = SessionStore(provider: FakeProvider())
        store.isProcessAlive = { _ in true }
        var a = s("a", .working); a.pid = 1; store.apply(.upsert(a))
        a.status = .done; a.updatedAt = .now.addingTimeInterval(-11 * 60); store.apply(.upsert(a))
        XCTAssertEqual(store.unseenCount, 1)
        store.prune(); XCTAssertEqual(store.unseenCount, 0, "ninguém olhou em 10 min")
        XCTAssertEqual(store.sessions.count, 1, "a sessão continua na lista; só o destaque some")
    }

    /// Pedido primeiro; no resto, pela última interação (a que terminou depois vem antes da que ainda trabalha desde antes). O destaque não conta.
    func testOrderIsByLastInteractionAndNeverByTheHighlight() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("seen", .done, at: .now.addingTimeInterval(-3600))))
        store.apply(.upsert(s("work", .working, at: .now.addingTimeInterval(-120))))
        store.apply(.upsert(s("fresh", .working))); store.apply(.upsert(s("fresh", .done)))
        store.apply(.upsert(s("ask", .waitingApproval)))
        XCTAssertEqual(store.ordered.map(\.id), ["ask", "fresh", "work", "seen"])
    }

    /// O defeito real: passar o mouse marcava como vista, a linha mudava de lugar e o clique caía em outra.
    func testMarkingSeenNeverMovesARow() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("old", .done, at: .now.addingTimeInterval(-3600))))
        for id in ["a", "b"] { store.apply(.upsert(s(id, .working))); store.apply(.upsert(s(id, .done))) }
        let before = store.ordered.map(\.id)
        XCTAssertEqual(store.unseenCount, 2)
        store.markSeen("a"); XCTAssertEqual(store.ordered.map(\.id), before, "a linha continua onde estava")
        store.markAllSeen(); XCTAssertEqual(store.ordered.map(\.id), before)
        XCTAssertEqual(store.unseenCount, 0)
    }

    func testBadgeOnlyCountsUnseenDone() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .working))); store.apply(.upsert(s("b", .working))); store.apply(.upsert(s("b", .done)))
        XCTAssertEqual(store.unseenCount, 1)
    }
}

final class UnseenLayoutTests: XCTestCase {
    private let notch = NotchMetrics(width: 190, height: 32)
    private func row(_ id: String, _ st: AgentStatus, unseen: Bool = false) -> AgentSession {
        var x = AgentSession(id: id, project: id, status: st, startedAt: .now, updatedAt: .now); x.unseen = unseen; return x
    }

    func testHighlightDoesNotChangeTheListHeight() {
        let plain = [row("a", .working), row("b", .done), row("c", .done)]
        let highlighted = [row("a", .working), row("b", .done, unseen: true), row("c", .done, unseen: true)]
        XCTAssertEqual(NotchLayout().size(.expanded, notch: notch, sessions: plain), NotchLayout().size(.expanded, notch: notch, sessions: highlighted),
                       "sem grupos, o destaque não ocupa espaço")
    }

    func testWindowStillFitsTheWorstCase() {
        let many = (0..<12).map { row("\($0)", $0 % 2 == 0 ? .done : .working, unseen: $0 % 2 == 0) }
        let window = NotchLayout.windowSize(notch: notch)
        XCTAssertLessThanOrEqual(NotchLayout(.maximum).size(.expanded, notch: notch, sessions: many).height, window.height)
    }
}

@MainActor
final class UnseenSnapshotTests: XCTestCase {
    func testRenderGroupedList() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider())
        func session(_ id: String, _ project: String, _ st: AgentStatus, _ msg: String, ago: TimeInterval) -> AgentSession {
            AgentSession(id: id, project: project, status: st, message: msg, startedAt: .now.addingTimeInterval(-ago - 600), updatedAt: .now.addingTimeInterval(-ago))
        }
        store.apply(.upsert(session("seen", "acme-backend", .done, "Concluído: 14 testes passando", ago: 3600)))
        store.apply(.upsert(session("w", "docs-site", .working, "", ago: 5)))
        for (id, p, m, ago) in [("f1", "api-v2-hoodie-plus", "Adicionei o alias hoodie-dc ao final do arquivo", 60.0), ("f2", "Filchr", "As duas coisas estão implementadas", 120.0)] {
            store.apply(.upsert(session(id, p, .working, "", ago: ago))); store.apply(.upsert(session(id, p, .done, m, ago: ago)))
        }
        store.apply(.usage(UsageInfo(fiveHour: 0.22, fiveHourResetsAt: .now.addingTimeInterval(17_280))))
        func render(_ name: String, height: CGFloat) throws {
            let v = ZStack(alignment: .top) { Color(white: 0.16); NotchView(store: store, notch: notch) }.frame(width: 560, height: height)
            let r = ImageRenderer(content: v); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        store.isExpanded = true                     // renderiza logo, com este estado
        try render("8-unseen-list", height: NotchLayout().size(.expanded, notch: notch, sessions: store.ordered).height + 10)
        store.isExpanded = false
        try render("8-unseen-closed", height: 60)
    }
}

@MainActor
final class IconStaysTests: XCTestCase {
    /// A conclusão não troca mais o ícone do Claude por um ✓: o sinal é o selo com número e a borda verde.
    func testCompletionSignalsAreBadgeAndBorderOnly() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "a", project: "a", status: .working, startedAt: .now, updatedAt: .now)))
        store.apply(.upsert(AgentSession(id: "a", project: "a", status: .done, startedAt: .now, updatedAt: .now)))
        XCTAssertEqual(store.unseenCount, 1, "selo com número")
        XCTAssertEqual(store.borderAlert, .done, "borda verde piscando")
    }
}

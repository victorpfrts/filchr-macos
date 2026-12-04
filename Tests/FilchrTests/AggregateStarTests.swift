import XCTest
@testable import Filchr

/// A estrela de resumo da pílula (fechada e cabeçalho) mostra o estado da sessão mais urgente, com o mesmo desenho dos cards.
@MainActor
final class AggregateStarTests: XCTestCase {
    /// "Não vista" é decidida pela loja: uma sessão que passa de trabalhando para concluída sem a conversa aberta.
    private func store(_ list: [AgentSession]) -> SessionStore {
        let s = SessionStore(provider: FakeProvider())
        for x in list {
            if x.unseen { var w = x; w.status = .working; w.unseen = false; s.apply(.upsert(w)) }
            s.apply(.upsert(x))
        }
        return s
    }
    private func session(_ id: String, _ st: AgentStatus, unseen: Bool = false, phase: AgentPhase = .idle) -> AgentSession {
        var x = AgentSession(id: id, project: id, cwd: "/p", status: st, startedAt: .now, updatedAt: .now); x.unseen = unseen; x.phase = phase; return x
    }

    func testWithoutSessionsTheStarIsIdle() {
        XCTAssertEqual(store([]).aggregateStar, .idle)
    }

    func testTheMostUrgentSessionDecidesTheStar() {
        XCTAssertEqual(store([session("a", .working, phase: .tool), session("b", .waitingApproval), session("c", .error)]).aggregateStar, .waiting, "pedido vale mais que erro e trabalho")
        XCTAssertEqual(store([session("a", .working), session("c", .error)]).aggregateStar, .error)
        XCTAssertEqual(store([session("a", .done, unseen: true), session("b", .working, phase: .thinking)]).aggregateStar, .working(.thinking), "trabalhando vale mais que concluída")
        XCTAssertEqual(store([session("a", .done, unseen: true), session("b", .done)]).aggregateStar, .done)
        XCTAssertEqual(store([session("a", .done)]).aggregateStar, .idle, "concluída já vista não chama atenção")
    }
}

/// A etiqueta "Claude" do cabeçalho do terminal usa a cor do estado da estrela ao lado.
final class ClaudeTintTests: XCTestCase {
    func testEachStateHasItsOwnColorAndOnlyWaitingKeepsTheBrandOrange() {
        XCTAssertEqual(ClaudeTerminalState.done.tint, .ok, "concluído: verde")
        XCTAssertEqual(ClaudeTerminalState.working(.thinking).tint, .info); XCTAssertEqual(ClaudeTerminalState.working(.tool).tint, .info)
        XCTAssertEqual(ClaudeTerminalState.error.tint, .bad)
        XCTAssertEqual(ClaudeTerminalState.waiting.tint, .claude, "pedindo você: o laranja")
        XCTAssertNotEqual(ClaudeTerminalState.idle.tint, .claude, "parado não é laranja")
    }
}

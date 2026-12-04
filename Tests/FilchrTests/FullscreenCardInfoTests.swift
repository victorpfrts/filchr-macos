import XCTest
@testable import Filchr

/// A regra pura da faixa de sessões: etiqueta de tipo e projeto do card.
@MainActor
final class FullscreenCardInfoTests: XCTestCase {
    private func agent(_ id: String, _ st: AgentStatus, started: TimeInterval = 0, cwd: String = "/p/a") -> AgentSession {
        AgentSession(id: id, project: id, cwd: cwd, status: st, startedAt: Date(timeIntervalSince1970: started), updatedAt: Date(timeIntervalSince1970: 1_000 - started))
    }
    private func card(_ s: AgentSession, terminal: TerminalSession? = nil) -> FullscreenAgents.Card { .init(selection: .agent(s.id), session: s, terminal: terminal) }
    private func terminal(_ kind: TerminalSession.Kind = .shell) -> TerminalSession { TerminalSession(kind: kind, directory: NSTemporaryDirectory(), command: "cat") }

    func testKindTellsWhereTheCardComesFrom() {
        let t = terminal(), c = terminal(.claude); defer { t.terminate(); c.terminate() }
        XCTAssertEqual(FullscreenAgents.kind(of: card(agent("a", .working), terminal: t)), .claude, "agente dentro de um terminal do Filchr")
        XCTAssertEqual(FullscreenAgents.kind(of: card(agent("b", .done))), .outside, "agente sem terminal do Filchr: de fora, só leitura")
        XCTAssertEqual(FullscreenAgents.kind(of: .init(selection: .terminal(t.id), session: nil, terminal: t)), .terminal)
        XCTAssertEqual(FullscreenAgents.kind(of: .init(selection: .terminal(c.id), session: nil, terminal: c)), .claude)
    }

    func testProjectOfACardIsTheMostSpecificFolderThatContainsIt() {
        let roots = ["/p", "/p/a", "/q"]
        XCTAssertEqual(FullscreenAgents.projectPath(of: card(agent("x", .done, cwd: "/p/a/src")), among: roots), "/p/a")
        XCTAssertEqual(FullscreenAgents.projectPath(of: card(agent("x", .done, cwd: "/p/b")), among: roots), "/p")
        XCTAssertNil(FullscreenAgents.projectPath(of: card(agent("x", .done, cwd: "/z")), among: roots))
        XCTAssertNil(FullscreenAgents.projectPath(of: card(agent("x", .done, cwd: "")), among: roots))
        XCTAssertNil(ProjectMatch.root(containing: "/pp", among: ["/p"]), "o prefixo de texto não basta: precisa ser pasta")
    }
}

/// O estado do card: fase, contadores, filtro e idade (esmaece aos 15 min, sai aos 30 só se for de fora).
@MainActor
final class FullscreenCardPhaseTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func agent(_ id: String, _ st: AgentStatus, unseen: Bool = false, idleMinutes: Double = 0) -> AgentSession {
        var s = AgentSession(id: id, project: id, cwd: "/p", status: st, startedAt: now.addingTimeInterval(-7200), updatedAt: now.addingTimeInterval(-idleMinutes * 60)); s.unseen = unseen; return s
    }
    private func card(_ s: AgentSession, terminal: TerminalSession? = nil) -> FullscreenAgents.Card { .init(selection: .agent(s.id), session: s, terminal: terminal) }

    func testPhaseOfASession() {
        XCTAssertEqual(FullscreenAgents.phase(of: agent("a", .waitingApproval)), .needsYou)
        XCTAssertEqual(FullscreenAgents.phase(of: agent("a", .error)), .error)
        XCTAssertEqual(FullscreenAgents.phase(of: agent("a", .working)), .running)
        XCTAssertEqual(FullscreenAgents.phase(of: agent("a", .done, unseen: true)), .finishedNew)
        XCTAssertEqual(FullscreenAgents.phase(of: agent("a", .done)), .finishedSeen)
        XCTAssertEqual(FullscreenAgents.Phase.needsYou.label, "Precisa de você")
    }

    func testTerminalPhaseDependsOnWhatRuns() {
        let t = TerminalSession(kind: .shell, directory: NSTemporaryDirectory(), command: "cat"); defer { t.terminate() }
        let c = FullscreenAgents.Card(selection: .terminal(t.id), session: nil, terminal: t)
        XCTAssertEqual(FullscreenAgents.phase(of: c, isBusy: { _ in false }), .idle)
        XCTAssertEqual(FullscreenAgents.phase(of: c, isBusy: { _ in true }), .running)
    }

    func testCountsAndFilter() {
        let t = TerminalSession(kind: .shell, directory: NSTemporaryDirectory(), command: "cat"); defer { t.terminate() }
        let cards = [card(agent("a", .working)), card(agent("b", .working)), card(agent("c", .waitingApproval)), card(agent("d", .error)), card(agent("e", .done)),
                     FullscreenAgents.Card(selection: .terminal(t.id), session: nil, terminal: t)]
        let counts = FullscreenAgents.counts(cards, isBusy: { _ in false })
        XCTAssertEqual(counts[.running], 2); XCTAssertEqual(counts[.needsYou], 2, "erro também pede você"); XCTAssertEqual(counts[.finished], 1)
        XCTAssertEqual(FullscreenAgents.apply(.running, to: cards, isBusy: { _ in false }).count, 2)
        XCTAssertEqual(FullscreenAgents.apply(nil, to: cards, isBusy: { _ in false }).count, 6, "sem filtro, todos (inclusive o terminal parado)")
        XCTAssertFalse(FullscreenAgents.apply(.finished, to: cards, isBusy: { _ in false }).contains { $0.terminal != nil }, "terminal parado não entra em nenhum filtro")
    }

    func testAgeFadesAt15AndRemovesAt30OnlyForOutsideSessionsAlreadySeen() {
        func age(_ s: AgentSession, terminal: TerminalSession? = nil) -> FullscreenAgents.Age { FullscreenAgents.age(of: card(s, terminal: terminal), now: now) }
        XCTAssertEqual(age(agent("a", .done, idleMinutes: 14)), .fresh)
        XCTAssertEqual(age(agent("a", .done, idleMinutes: 15)), .faded)
        XCTAssertEqual(age(agent("a", .done, idleMinutes: 29)), .faded)
        XCTAssertEqual(age(agent("a", .done, idleMinutes: 30)), .hidden, "de fora e já vista: sai da faixa")
        let t = TerminalSession(kind: .claude, directory: NSTemporaryDirectory(), command: "cat"); defer { t.terminate() }
        XCTAssertEqual(age(agent("a", .done, idleMinutes: 300), terminal: t), .faded, "o terminal vivo nunca some, só esmaece")
        XCTAssertEqual(age(agent("a", .done, unseen: true, idleMinutes: 300)), .fresh, "ainda não vista: não envelhece")
        XCTAssertEqual(age(agent("a", .working, idleMinutes: 300)), .fresh); XCTAssertEqual(age(agent("a", .waitingApproval, idleMinutes: 300)), .fresh)
    }

    func testStripKeepsTheSelectedCardEvenWhenItAged() {
        let old = card(agent("old", .done, idleMinutes: 60)), fresh = card(agent("new", .working))
        XCTAssertEqual(FullscreenAgents.stripCards([old, fresh], filter: nil, selected: nil, now: now).map(\.id), [fresh.id])
        XCTAssertEqual(FullscreenAgents.stripCards([old, fresh], filter: nil, selected: old.selection, now: now).count, 2, "o escolhido continua à vista")
        XCTAssertEqual(FullscreenAgents.stripCards([old, fresh], filter: .running, selected: nil, now: now).map(\.id), [fresh.id])
    }

    func testTheStarMovesLikeThePillForEachPhase() {
        func star(_ p: FullscreenAgents.Phase, _ a: AgentPhase = .idle) -> ClaudeTerminalState { FullscreenAgents.starState(for: p, agentPhase: a) }
        XCTAssertEqual(star(.needsYou), .waiting, "pedindo você: o pulso forte")
        XCTAssertEqual(star(.error), .error)
        XCTAssertEqual(star(.running, .thinking), .working(.thinking), "pensando respira")
        XCTAssertEqual(star(.running, .tool), .working(.tool), "ferramenta gira")
        XCTAssertEqual(star(.finishedNew), .done, "concluída nova: pisca e leva o ✓")
        XCTAssertEqual(star(.finishedSeen), .idle); XCTAssertEqual(star(.idle), .idle)
    }
}

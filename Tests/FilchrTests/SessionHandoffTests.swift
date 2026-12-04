import XCTest
@testable import Filchr

final class SessionHandoffPlanTests: XCTestCase {
    private func session(_ st: AgentStatus = .done, pid: Int32 = 4821, cwd: String = "/proj") -> AgentSession {
        AgentSession(id: "37077f2f", project: "proj", cwd: cwd, status: st, pid: pid, startedAt: .now, updatedAt: .now)
    }
    private func plan(_ s: AgentSession, filchr: Bool = false, ptyd: Bool = false, claude: Bool = true) -> HandoffPlan {
        SessionHandoff.plan(for: s, inFilchrTerminal: filchr, inPtyd: ptyd, isOwnClaude: { _ in claude })
    }

    func testParadaPodeMoverTrabalhandoEspera() {
        XCTAssertEqual(plan(session(.done)), .ready)
        XCTAssertEqual(plan(session(.error)), .ready)
        XCTAssertEqual(plan(session(.working)), .waitForTurn)
    }

    func testPedindoPermissaoBloqueia() {
        XCTAssertEqual(plan(session(.waitingApproval)), .blockedByApproval)
    }

    func testQuemJaEstaNoFilchrOuNoPtydNaoPrecisaMover() {
        if case .unavailable(let m) = plan(session(), filchr: true) { XCTAssertTrue(m.contains("já está num terminal do Filchr")) } else { XCTFail() }
        if case .unavailable(let m) = plan(session(), ptyd: true) { XCTAssertTrue(m.contains("Mostrar")) } else { XCTFail() }
    }

    func testSemPidSemPastaOuProcessoQueNaoEhClaudeNaoDa() {
        for s in [session(pid: 0), session(pid: 1), session(cwd: "")] { if case .unavailable = plan(s) {} else { XCTFail("\(s)") } }
        if case .unavailable(let m) = plan(session(), claude: false) { XCTAssertTrue(m.contains("não é mais um Claude seu")) } else { XCTFail() }
        XCTAssertEqual(plan(session(.working), claude: true), .waitForTurn)
    }

    func testOProprioProcessoDeTesteNaoEUmClaudeSeu() {
        XCTAssertFalse(ProcessProbe.isOwnClaude(getpid()))
        XCTAssertFalse(ProcessProbe.isOwnClaude(0)); XCTAssertFalse(ProcessProbe.isOwnClaude(1))
    }
}

final class SessionHandoffRunTests: XCTestCase {
    private let s = AgentSession(id: "abc", project: "p", cwd: "/proj", status: .done, pid: 777, startedAt: .now, updatedAt: .now)

    private final class Box { var signals: [(Int32, Int32)] = []; var opened: [(String, String)] = []; var dismissed: [String] = []; var aliveFor = 0; var slept: Duration = .zero; var openOK = true }
    private func deps(_ b: Box, claude: Bool = true) -> SessionHandoff.Deps {
        .init(isOwnClaude: { _ in claude }, signal: { b.signals.append(($0, $1)) },
              isAlive: { _ in if b.aliveFor > 0 { b.aliveFor -= 1; return true }; return false },
              open: { b.opened.append(($0, $1)); return b.openOK }, dismiss: { b.dismissed.append($0) }, sleep: { b.slept += $0 })
    }

    func testEncerraComSigtermEsperaAbreRetomadaETiraOCard() async {
        let b = Box(); b.aliveFor = 3                      // ainda vivo nas 3 primeiras conferências
        let r = await SessionHandoff.run(s, deps: deps(b))
        XCTAssertEqual(r, .moved)
        XCTAssertEqual(b.signals.map(\.1), [SIGTERM]); XCTAssertEqual(b.signals.first?.0, 777)
        XCTAssertEqual(b.opened.first?.0, "abc"); XCTAssertEqual(b.opened.first?.1, "/proj")
        XCTAssertEqual(b.dismissed, ["abc"])
    }

    func testSoAbreDepoisQueOProcessoSumiu() async {
        let b = Box(); b.aliveFor = 1_000
        let r = await SessionHandoff.run(s, deps: deps(b))
        XCTAssertEqual(r, .stillRunning, "não saiu no prazo: o Filchr não força sozinho")
        XCTAssertTrue(b.opened.isEmpty); XCTAssertTrue(b.dismissed.isEmpty)
        XCTAssertGreaterThanOrEqual(b.slept, SessionHandoff.terminateGrace); XCTAssertEqual(b.signals.map(\.1), [SIGTERM])
    }

    func testForcarUsaSigkillEUmPrazoMenor() async {
        let b = Box(); b.aliveFor = 1_000
        let r = await SessionHandoff.run(s, force: true, deps: deps(b))
        XCTAssertEqual(r, .stillRunning); XCTAssertEqual(b.signals.map(\.1), [SIGKILL])
        XCTAssertGreaterThanOrEqual(b.slept, SessionHandoff.forceGrace); XCTAssertLessThan(b.slept, SessionHandoff.terminateGrace)
        b.aliveFor = 0
        let again = await SessionHandoff.run(s, force: true, deps: deps(b)); XCTAssertEqual(again, .moved)
    }

    /// Regressão: depois de esperar o processo sair, `open` e `dismiss` têm de rodar na thread principal (criam terminal e mexem na lista).
    func testOpenEDismissRodamNaThreadPrincipalMesmoDepoisDeEsperar() async {
        var openedOnMain: Bool?, dismissedOnMain: Bool?
        var alive = 3
        let d = SessionHandoff.Deps(isOwnClaude: { _ in true }, signal: { _, _ in }, isAlive: { _ in if alive > 0 { alive -= 1; return true }; return false },
                                    open: { _, _ in openedOnMain = Thread.isMainThread; return true }, dismiss: { _ in dismissedOnMain = Thread.isMainThread },
                                    sleep: { try? await Task.sleep(for: $0) })          // uma espera de verdade: suspende e retoma onde o executor mandar
        let r = await SessionHandoff.run(s, deps: d)
        XCTAssertEqual(r, .moved)
        XCTAssertEqual(openedOnMain, true, "open abre um terminal: só na thread principal")
        XCTAssertEqual(dismissedOnMain, true)
    }

    func testNaoAgeSobreProcessoQueNaoEClaude() async {
        let b = Box()
        let again = await SessionHandoff.run(s, deps: deps(b, claude: false)); XCTAssertEqual(again, .notClaude)
        XCTAssertTrue(b.signals.isEmpty, "nenhum sinal para processo alheio")
    }

    func testFalhaAoAbrirNaoTiraOCardDeFora() async {
        let b = Box(); b.openOK = false
        let again = await SessionHandoff.run(s, deps: deps(b)); XCTAssertEqual(again, .openFailed)
        XCTAssertTrue(b.dismissed.isEmpty)
    }
}

@MainActor
final class HandoffQueueTests: XCTestCase {
    private func session(_ id: String, _ st: AgentStatus) -> AgentSession { AgentSession(id: id, project: "p", cwd: "/p", status: st, pid: 5, startedAt: .now, updatedAt: .now) }

    func testEsperaOTurnoETransferiQuandoParar() {
        let q = HandoffQueue()
        var performed: [String] = []
        q.plan = { s in s.status == .working ? .waitForTurn : (s.status == .waitingApproval ? .blockedByApproval : .ready) }
        q.perform = { performed.append($0.id) }
        q.wait("a")
        q.evaluate([session("a", .working)]); XCTAssertTrue(q.isWaiting("a")); XCTAssertTrue(performed.isEmpty)
        q.evaluate([session("a", .waitingApproval)]); XCTAssertTrue(q.isWaiting("a"), "pedido de permissão: segue esperando")
        q.evaluate([session("a", .done)]); XCTAssertFalse(q.isWaiting("a")); XCTAssertEqual(performed, ["a"])
        q.evaluate([session("a", .done)]); XCTAssertEqual(performed, ["a"], "uma vez só")
    }

    func testDescartaQuandoASessaoSomeOuDeixaDePoder() {
        let q = HandoffQueue()
        q.plan = { $0.id == "b" ? .unavailable("x") : .waitForTurn }
        q.perform = { _ in XCTFail() }
        q.wait("a"); q.wait("b")
        q.evaluate([session("b", .done)])
        XCTAssertFalse(q.isWaiting("a"), "a sessão sumiu"); XCTAssertFalse(q.isWaiting("b"), "deixou de poder")
    }

    func testCancelarETempoLimite() {
        let q = HandoffQueue()
        var clock = Date(timeIntervalSince1970: 1_000)
        q.now = { clock }
        q.plan = { _ in .waitForTurn }
        q.wait("a"); q.wait("b"); q.cancel("a")
        XCTAssertFalse(q.isWaiting("a"))
        clock = clock.addingTimeInterval(HandoffQueue.expiresAfter + 1)
        q.evaluate([session("b", .working)])
        XCTAssertFalse(q.isWaiting("b"), "esperou demais: o pedido vence")
    }

    func testContinuarAbreARetomadaNaPastaDaConversa() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ho-\(UUID().uuidString)")))
        var asked: ConversationSummary?
        shell.claudeResumeFactory = { c in asked = c; return TerminalSession(kind: .claude, directory: c.cwd, command: "exec /usr/bin/true") }
        XCTAssertTrue(shell.continueConversation(id: "abc-123", cwd: NSTemporaryDirectory()))
        XCTAssertEqual(asked?.id, "abc-123"); XCTAssertEqual(asked?.cwd, NSTemporaryDirectory())
        XCTAssertEqual(shell.terminalList.count, 1)
        XCTAssertFalse(shell.continueConversation(id: "x", cwd: "/pasta/que/nao/existe"), "pasta que sumiu: não abre")
        shell.endAll()
    }
}

/// O encerramento de verdade: um processo cujo executável se chama `claude` (cópia do binário do Filchr, parado), sinal real, espera real.
final class SessionHandoffRealProcessTests: XCTestCase {
    func testEncerraUmClaudeDeVerdadeEAbreARetomada() async throws {
        let host = Bundle(for: SessionHandoffRealProcessTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Filchr")
        guard FileManager.default.isExecutableFile(atPath: host.path) else { throw XCTSkip("binário Filchr não está ao lado do xctest") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(atPath: (PtyPaths.socketPath(dataDir: dir) as NSString).deletingLastPathComponent) }
        let fake = dir.appendingPathComponent("claude")
        try FileManager.default.copyItem(at: host, to: fake)
        let p = Process(); p.executableURL = fake; p.arguments = ["ptyd"]; p.environment = ["FILCHR_DATA_DIR": dir.path]
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !ProcessProbe.isOwnClaude(p.processIdentifier) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(ProcessProbe.isOwnClaude(p.processIdentifier), "o executável chamado claude, do mesmo usuário, é reconhecido")
        XCTAssertFalse(ProcessProbe.isOwnClaude(getpid()), "o processo de teste não é")

        var s = AgentSession(id: "conv-1", project: "p", cwd: dir.path, status: .done, pid: p.processIdentifier, startedAt: .now, updatedAt: .now)
        XCTAssertEqual(SessionHandoff.plan(for: s, inFilchrTerminal: false, inPtyd: false, isOwnClaude: ProcessProbe.isOwnClaude), .ready)
        s.status = .working
        XCTAssertEqual(SessionHandoff.plan(for: s, inFilchrTerminal: false, inPtyd: false, isOwnClaude: ProcessProbe.isOwnClaude), .waitForTurn)
        s.status = .done

        var opened: [(String, String)] = [], dismissed: [String] = []
        let r = await SessionHandoff.run(s, deps: .live(open: { opened.append(($0, $1)); return true }, dismiss: { dismissed.append($0) }))
        XCTAssertEqual(r, .moved)
        XCTAssertFalse(p.isRunning, "o processo foi encerrado de verdade")
        XCTAssertEqual(opened.first?.0, "conv-1"); XCTAssertEqual(dismissed, ["conv-1"])
    }
}

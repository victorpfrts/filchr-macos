import XCTest
@testable import Filchr

final class QuitPolicyTests: XCTestCase {
    private func plan(_ local: Int = 0, _ persistent: Int = 0, _ busy: Int = 0, _ p: QuitPreference = .ask) -> QuitPlan {
        QuitPolicy.plan(local: local, persistent: persistent, busyPersistent: busy, preference: p)
    }

    func testNadaAbertoSaiDireto() {
        for p in QuitPreference.allCases { XCTAssertEqual(plan(0, 0, 0, p), .quit(endAll: false)) }
    }

    func testSoPersistentesParadosSaemSemPerguntarEMantem() {
        XCTAssertEqual(plan(0, 3, 0, .ask), .quit(endAll: false))
    }

    func testPersistenteOcupadoPerguntaComPreferenciaPerguntar() {
        XCTAssertEqual(plan(0, 2, 1, .ask), .askChoice(busy: 1))
        XCTAssertEqual(plan(0, 2, 2, .ask), .askChoice(busy: 2))
    }

    func testPreferenciaMantemOuEncerraNuncaPergunta() {
        XCTAssertEqual(plan(0, 2, 2, .keep), .quit(endAll: false))
        XCTAssertEqual(plan(0, 2, 2, .end), .quit(endAll: true))
        XCTAssertEqual(plan(0, 2, 0, .end), .quit(endAll: true), "encerrar sempre vale mesmo com os terminais parados")
    }

    func testTerminalLocalSempreAvisaEAPreferenciaEncerrarLevaOsPersistentesJunto() {
        XCTAssertEqual(plan(1, 0, 0, .ask), .warnLocal(endAll: false))
        XCTAssertEqual(plan(1, 2, 2, .keep), .warnLocal(endAll: false))
        XCTAssertEqual(plan(1, 2, 0, .end), .warnLocal(endAll: true))
        XCTAssertEqual(plan(1, 0, 0, .end), .warnLocal(endAll: false), "sem persistentes não há o que encerrar além do local")
    }

    func testTextoDoAvisoDeEscolha() {
        XCTAssertTrue(QuitGuard.choiceMessage(busy: 1).detail.contains("1 terminal com trabalho em andamento"))
        XCTAssertTrue(QuitGuard.choiceMessage(busy: 1).detail.contains("ele continua em segundo plano e volta"))
        XCTAssertTrue(QuitGuard.choiceMessage(busy: 3).detail.contains("3 terminais com trabalho em andamento"))
        XCTAssertTrue(QuitGuard.choiceMessage(busy: 3).detail.contains("eles continuam em segundo plano e voltam"))
    }

    func testPreferenciaVoltaDoArquivoEAusenteVirarPerguntar() throws {
        var s = LayoutSettings(); s.quitWithTerminals = .end
        let back = try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.quitWithTerminals, .end)
        XCTAssertEqual(try JSONDecoder().decode(LayoutSettings.self, from: Data("{}".utf8)).quitWithTerminals, .ask)
        XCTAssertFalse(LayoutSettings().persistentTerminals, "a persistência continua desligada por padrão")
    }
}

final class PtyBackgroundSnapshotTests: XCTestCase {
    private func info(_ id: String, attached: Int = 0, exit: Int32? = nil, by: String? = nil) -> PtyProtocol.SessionInfo {
        .init(id: id, pid: 10, kind: "shell", cwd: "/tmp/\(id)", cols: 80, rows: 24, startedAt: 0, attached: attached, exitCode: exit, attachedBy: by)
    }

    func testSegundoPlanoSaoOsVivosSemNinguemAnexado() {
        let s = PtyBackgroundSnapshot.make(list: [info("a"), info("b", attached: 1, by: "app"), info("c", exit: 0)], ack: .init(v: 1, pid: 9, build: "B"), currentBuild: "B", isBusy: { $0 == "a" })
        XCTAssertTrue(s.running); XCTAssertEqual(s.background.map(\.id), ["a"]); XCTAssertEqual(s.aliveTotal, 2)
        XCTAssertFalse(s.stale); XCTAssertEqual(s.busy, ["a"])
    }

    func testConversaAbertaEmOutroTerminalTambemEhDeSegundoPlano() {
        let s = PtyBackgroundSnapshot.make(list: [info("app", attached: 1, by: "app"), info("fora", attached: 1, by: "cli"), info("livre")], ack: .init(v: 1, pid: 9, build: "B"), currentBuild: "B")
        XCTAssertEqual(s.background.map(\.id), ["fora", "livre"], "só o que o app já tem anexado fica de fora da lista")
        XCTAssertEqual(s.aliveTotal, 3)
    }

    func testPtydAntigoNaoDizQuemEstaAnexadoEUsaOCriterioDeNinguemAnexado() {
        let list = [info("doApp", attached: 1, by: nil), info("livre", attached: 0, by: nil)]          // o ptyd velho nunca preenche attachedBy
        let velho = PtyBackgroundSnapshot.make(list: list, ack: .init(v: 1, pid: 9, build: "velho"), currentBuild: "novo")
        XCTAssertEqual(velho.background.map(\.id), ["livre"], "o terminal que o app já tem não vira duplicata na lista")
        let novo = PtyBackgroundSnapshot.make(list: list, ack: .init(v: 1, pid: 9, build: "novo"), currentBuild: "novo")
        XCTAssertEqual(novo.background.map(\.id), ["doApp", "livre"], "com o ptyd novo, attachedBy nil quer dizer que ninguém identificou: ambos contam")
    }

    func testBuildDiferenteOuAusenteEhAntigo() {
        XCTAssertTrue(PtyBackgroundSnapshot.make(list: [], ack: .init(v: 1, pid: 9, build: "velho"), currentBuild: "novo").stale)
        XCTAssertTrue(PtyBackgroundSnapshot.make(list: [], ack: .init(v: 1, pid: 9, build: nil), currentBuild: "novo").stale, "ptyd de antes do identificador também é antigo")
    }

    func testSemDaemonNaoEstaRodando() {
        XCTAssertEqual(PtyBackgroundSnapshot.make(list: nil, ack: nil, currentBuild: "x"), PtyBackgroundSnapshot())
        XCTAssertFalse(PtyBackgroundSnapshot().running)
    }

    func testIdadeEmTexto() {
        let now = Date(timeIntervalSince1970: 100_000)
        XCTAssertEqual(TerminalsSettingsSection.age(100_000 - 20, now: now), "agora")
        XCTAssertEqual(TerminalsSettingsSection.age(100_000 - 600, now: now), "há 10 min")
        XCTAssertEqual(TerminalsSettingsSection.age(100_000 - 3 * 3600 - 12 * 60, now: now), "há 3 h 12 min")
        XCTAssertEqual(TerminalsSettingsSection.age(100_000 - 26 * 3600, now: now), "há 1 d 2 h")
    }
}

/// A lista de segundo plano e o "Mostrar", contra um ptyd de verdade rodando no processo de teste.
@MainActor
final class PtyBackgroundStoreTests: XCTestCase {
    private var dir: URL!
    private var daemon: PtyDaemon!
    private var client: PtyClient!
    private let env = ["SHELL": "/bin/sh", "PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptybg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        daemon = PtyDaemon(dataDir: dir); daemon.onShutdown = {}
        XCTAssertEqual(daemon.start(), .started)
        client = PtyClient(dataDir: dir, launch: { _ in false })
        TerminalSession.persistenceEnabled = { true }; TerminalSession.adoptOrphans = false
        TerminalSession.ptyClient = { [dir] in PtyClient(dataDir: dir!, launch: { _ in false }) }
    }
    override func tearDown() async throws {
        TerminalSession.persistenceEnabled = { Preferences.shared.settings.persistentTerminals }
        TerminalSession.ptyClient = { PtyClient() }
        daemon.stop(); try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(atPath: (daemon.socketPath as NSString).deletingLastPathComponent)
    }

    private func store() -> PtyBackgroundStore {
        let s = PtyBackgroundStore(); s.client = { [client] in client! }; return s
    }
    private func spawn(_ cwd: String = "/tmp", kind: String = "shell", script: String = "sleep 30") throws -> PtyProtocol.Spawned {
        try XCTUnwrap(client.spawn(.init(kind: kind, cwd: cwd, exe: "/bin/sh", args: ["/bin/sh", "-c", script], env: ["PATH=/usr/bin:/bin"], cols: 80, rows: 24)))
    }
    private func wait(_ s: TimeInterval = 5, until c: () -> Bool) { let d = Date().addingTimeInterval(s); while Date() < d, !c() { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) } }

    func testListaOsDeSegundoPlanoEEncerra() async throws {
        let a = try spawn("/tmp"), b = try spawn(NSTemporaryDirectory())
        let st = store(); await st.refresh()
        XCTAssertTrue(st.snapshot.running); XCTAssertEqual(Set(st.snapshot.background.map(\.id)), [a.id, b.id])
        let (stream, _) = try XCTUnwrap(client.attach(id: b.id, replay: false, cols: 80, rows: 24))        // o app está com o b: sai da lista
        await st.refresh()
        XCTAssertEqual(st.snapshot.background.map(\.id), [a.id]); XCTAssertEqual(st.snapshot.aliveTotal, 2)
        await st.end(try XCTUnwrap(st.snapshot.background.first))
        XCTAssertTrue(st.snapshot.background.isEmpty); XCTAssertEqual(st.snapshot.aliveTotal, 1)
        stream.close(); client.kill(id: b.id, forget: true)
    }

    func testEncerrarTodosDeSegundoPlano() async throws {
        _ = try spawn(); _ = try spawn(); _ = try spawn()
        let st = store(); await st.refresh()
        XCTAssertEqual(st.snapshot.background.count, 3)
        await st.endAllBackground()
        XCTAssertTrue(st.snapshot.background.isEmpty)
    }

    func testMostrarTrazOTerminalParaATelaComATelaDeVolta() throws {
        let sp = try spawn("/tmp", script: "echo veio-do-segundo-plano; sleep 30")
        wait { (self.client.list()?.first?.attached ?? 1) == 0 }
        let info = try XCTUnwrap(client.list()?.first { $0.id == sp.id })
        let shell = ShellState(notes: NoteStore(dir: dir.appendingPathComponent("notes")))
        XCTAssertTrue(shell.showBackground(info))
        let t = try XCTUnwrap(shell.terminal)
        XCTAssertTrue(t.isPersistent); XCTAssertEqual(t.shellPid, sp.pid)
        wait { t.screenText.contains("veio-do-segundo-plano") }
        XCTAssertTrue(t.screenText.contains("veio-do-segundo-plano"))
        XCTAssertEqual(shell.persistentTerminalCount, 1); XCTAssertEqual(shell.liveTerminalCount, 0, "persistente não conta como terminal que morre ao sair")
        XCTAssertEqual(client.list()?.count, 1, "adotou, não abriu outro")
        shell.endAll()
        wait(8) { self.client.list()?.isEmpty == true }
        XCTAssertEqual(client.list()?.isEmpty, true)
    }

    func testMostrarDeUmQueJaAcabouNaoAbreNada() throws {
        let sp = try spawn(script: "exit 0")
        wait { self.client.list()?.first?.exitCode != nil }
        var info = try XCTUnwrap(client.list()?.first)
        info.exitCode = nil          // a lista da tela estava velha: o terminal acabou depois
        let shell = ShellState(notes: NoteStore(dir: dir.appendingPathComponent("notes")))
        XCTAssertFalse(shell.showBackground(info)); XCTAssertNil(shell.terminal)
        XCTAssertTrue(shell.terminalList.isEmpty, "não sobrou terminal local no lugar")
        client.kill(id: sp.id, forget: true)
    }

    func testOcupadosContaShellComComandoEClaudeTrabalhando() throws {
        let shell = ShellState(notes: NoteStore(dir: dir.appendingPathComponent("notes")))
        let a = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)
        let c = TerminalSession(kind: .claude, directory: "/tmp", command: "exec sleep 30", environment: env)
        shell.register(a); shell.register(c)
        XCTAssertEqual(shell.persistentTerminalCount, 2)
        XCTAssertEqual(shell.busyPersistentTerminalCount(sessions: []), 0, "parados")
        a.send("sleep 30\r"); wait { a.isBusy }
        XCTAssertEqual(shell.busyPersistentTerminalCount(sessions: []), 1)
        var s = AgentSession(id: "1", project: "p", cwd: "/tmp", status: .working, startedAt: .now, updatedAt: .now); s.pid = 4242
        XCTAssertEqual(shell.busyPersistentTerminalCount(sessions: [s], isInside: { $0 == 4242 && $1 == c.shellPid }), 2)
        s.status = .done
        XCTAssertEqual(shell.busyPersistentTerminalCount(sessions: [s], isInside: { _, _ in true }), 1)
        shell.endAll()
    }

    func testProcessoAntigoSemTerminaisVivosSeEncerraSozinho() async throws {
        let done = expectation(description: "ptyd saiu"); daemon.onShutdown = { done.fulfill() }
        daemon.build = "build-velho"
        let st = store(); st.currentBuild = "build-novo"
        await st.refresh()
        XCTAssertTrue(st.snapshot.stale)
        await fulfillment(of: [done], timeout: 5)
    }

    func testProcessoAntigoComTerminaisVivosNaoEhReiniciadoSemPedir() async throws {
        daemon.onShutdown = { XCTFail("não devia encerrar com terminais vivos") }
        daemon.build = "build-velho"
        let sp = try spawn()
        let st = store(); st.currentBuild = "build-novo"
        await st.refresh()
        XCTAssertTrue(st.snapshot.stale); XCTAssertEqual(st.snapshot.aliveTotal, 1)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNotNil(client.list(), "segue no ar")
        client.kill(id: sp.id, forget: true)
    }
}

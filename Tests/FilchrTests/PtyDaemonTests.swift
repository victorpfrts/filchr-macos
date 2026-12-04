import XCTest
@testable import Filchr

/// O ptyd de verdade (sockets, PTYs e processos), rodando dentro do processo de teste numa pasta temporária.
final class PtyDaemonTests: XCTestCase {
    private var dir: URL!
    private var daemon: PtyDaemon!
    private var client: PtyClient!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptyd-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        daemon = PtyDaemon(dataDir: dir)
        daemon.onShutdown = {}          // o padrão é exit(0): nos testes só os de encerramento trocam isto
        XCTAssertEqual(daemon.start(), .started)
        client = PtyClient(dataDir: dir, launch: { _ in false })
    }
    override func tearDown() { daemon.stop(); try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(atPath: (daemon.socketPath as NSString).deletingLastPathComponent) }

    private func spawn(_ script: String, cwd: String = "/tmp", kind: String = "shell") throws -> PtyProtocol.Spawned {
        try XCTUnwrap(client.spawn(.init(kind: kind, cwd: cwd, exe: "/bin/sh", args: ["/bin/sh", "-c", script], env: ["PATH=/usr/bin:/bin", "TERM=xterm-256color"], cols: 80, rows: 24)))
    }

    /// Lê do fluxo até o texto aparecer (ou dar tempo).
    private func collect(_ stream: PtyStream, until needle: String, seconds: TimeInterval = 5) -> (text: String, exit: Int32??) {
        var text = "", exit: Int32??
        stream.onData = { text += String(decoding: $0, as: UTF8.self) }
        stream.onExit = { exit = .some($0) }
        stream.start()
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !(text.contains(needle) && (needle.isEmpty || true)) { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return (text, exit)
    }

    private func runLoop(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func testAbreUmTerminalEMostraNaListaEAnexaVendoASaida() throws {
        let s = try spawn("echo ola-ptyd; sleep 30")
        let list = try XCTUnwrap(client.list())
        XCTAssertEqual(list.map(\.id), [s.id]); XCTAssertEqual(list[0].cwd, "/tmp"); XCTAssertEqual(list[0].kind, "shell"); XCTAssertEqual(list[0].attached, 0)
        let (stream, info) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 100, rows: 30))
        XCTAssertEqual(info.pid, s.pid); XCTAssertEqual(info.cols, 100)
        let r = collect(stream, until: "ola-ptyd")
        XCTAssertTrue(r.text.contains("ola-ptyd"), r.text)
        stream.close()
        client.kill(id: s.id, forget: true)
    }

    func testReanexarRecebeOAnelDoQueJaFoiEscrito() throws {
        let s = try spawn("echo primeira-linha; sleep 30")
        let (a, _) = try XCTUnwrap(client.attach(id: s.id, replay: false, cols: 80, rows: 24))
        _ = collect(a, until: "primeira-linha")
        a.close()                                                        // o "app" fecha; o terminal segue
        runLoop(0.2)
        XCTAssertEqual(try XCTUnwrap(client.list()).first?.attached, 0)
        let (b, _) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 80, rows: 24))
        let r = collect(b, until: "primeira-linha")
        XCTAssertTrue(r.text.contains("primeira-linha"), "o replay devolve o que já tinha saído")
        b.close(); client.kill(id: s.id, forget: true)
    }

    func testEntradaChegaAoProcessoEResizeMudaOTamanho() throws {
        let s = try spawn("stty -echo; read x; echo resp-$x; stty size; sleep 30")
        let (st, _) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 80, rows: 24))
        var text = ""
        st.onData = { text += String(decoding: $0, as: UTF8.self) }; st.start()
        st.resize(cols: 120, rows: 40)
        runLoop(0.3)
        st.input(Array("abc\r".utf8)[...])
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !text.contains("40 120") { runLoop(0.02) }
        XCTAssertTrue(text.contains("resp-abc"), text); XCTAssertTrue(text.contains("40 120"), text)
        st.close(); client.kill(id: s.id, forget: true)
    }

    func testSaidaDoProcessoChegaComCodigoEOEstadoFicaNoDaemon() throws {
        let s = try spawn("echo fim; exit 7")
        let (st, _) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 80, rows: 24))
        var code: Int32??
        st.onExit = { code = .some($0) }; st.onData = { _ in }; st.start()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, code == nil { runLoop(0.02) }
        XCTAssertEqual(code, .some(7))
        let status = try XCTUnwrap(client.status(id: s.id))
        XCTAssertFalse(status.alive); XCTAssertEqual(status.exitCode, 7)
        st.close()
        let (again, info) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 80, rows: 24))      // reanexar a um que já saiu informa o código
        XCTAssertEqual(info.exitCode, 7); again.close()
        client.kill(id: s.id, forget: true)
        XCTAssertTrue(try XCTUnwrap(client.list()).isEmpty)
    }

    func testEstadoMostraSeHaComandoEmPrimeiroPlano() throws {
        let s = try spawn("sleep 30")        // o sh vira o sleep (exec) ou o roda em primeiro plano; de qualquer forma há um filho em primeiro plano ou o próprio
        runLoop(0.3)
        let st = try XCTUnwrap(client.status(id: s.id))
        XCTAssertTrue(st.alive); XCTAssertEqual(st.pid, s.pid)
        client.kill(id: s.id, forget: true)
    }

    func testEncerrarComForgetMataEEsquece() throws {
        let s = try spawn("sleep 30")
        XCTAssertTrue(client.kill(id: s.id, forget: true))
        let deadline = Date().addingTimeInterval(2.5)        // antes dos 3 s do SIGKILL: o SIGHUP chega de verdade (o filho não herda sinais bloqueados)
        while Date() < deadline, !(try XCTUnwrap(client.list())).isEmpty { runLoop(0.05) }
        XCTAssertTrue(try XCTUnwrap(client.list()).isEmpty)
        XCTAssertNotEqual(kill(s.pid, 0), 0)                                     // o processo não existe mais
    }

    func testSegundoAppAssumeOTerminalEOPrimeiroEhDesconectado() throws {
        let s = try spawn("sleep 30")
        let (a, _) = try XCTUnwrap(client.attach(id: s.id, replay: false, cols: 80, rows: 24))
        var closed = false
        a.onClose = { closed = true }; a.onData = { _ in }; a.start()
        let (b, _) = try XCTUnwrap(client.attach(id: s.id, replay: false, cols: 80, rows: 24))
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !closed { runLoop(0.02) }
        XCTAssertTrue(closed)
        XCTAssertEqual(try XCTUnwrap(client.list()).first?.attached, 1)
        b.close(); client.kill(id: s.id, forget: true)
    }

    func testSoOClaudeRecebeSigwinchAoReanexarComReplay() throws {
        let script = "$SIG{WINCH}=sub{print qq(GOT-WINCH\\n)}; $|=1; print qq(pronto\\n); sleep 1 while 1"
        func start(kind: String) throws -> PtyProtocol.Spawned {
            try XCTUnwrap(client.spawn(.init(kind: kind, cwd: "/tmp", exe: "/usr/bin/perl", args: ["perl", "-e", script], env: ["PATH=/usr/bin:/bin"], cols: 80, rows: 24)))
        }
        func reattachText(_ s: PtyProtocol.Spawned) throws -> String {
            let (st, _) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 0, rows: 0))      // 0x0: sem redimensionar, só o sinal conta
            var text = ""
            st.onData = { text += String(decoding: $0, as: UTF8.self) }; st.start()
            runLoop(1.2); st.close(); return text
        }
        let claude = try start(kind: "claude"), shell = try start(kind: "shell")
        runLoop(0.4)
        let ct = try reattachText(claude)
        XCTAssertTrue(ct.contains("GOT-WINCH"), "o Claude é mandado redesenhar. RECEBIDO: \(ct.debugDescription) LOG: \((try? String(contentsOfFile: PtyPaths.logPath(dataDir: dir))) ?? "")")
        XCTAssertFalse(try reattachText(shell).contains("GOT-WINCH"), "o shell não leva sinal ao reanexar")
        client.kill(id: claude.id, forget: true); client.kill(id: shell.id, forget: true)
    }

    func testProgramaInvalidoEIdInexistenteDaoErroSemDerrubarODaemon() throws {
        XCTAssertNil(client.spawn(.init(kind: "shell", cwd: "/tmp", exe: "/nao/existe", args: ["x"], env: [], cols: 80, rows: 24)))
        XCTAssertNil(client.attach(id: "naoexiste", replay: true, cols: 80, rows: 24))
        XCTAssertNil(client.status(id: "naoexiste"))
        XCTAssertNotNil(client.list())
    }

    func testHelloTrazOBuildDoDaemon() throws {
        daemon.build = "123-456"
        let ack = try XCTUnwrap(client.ack())
        XCTAssertEqual(ack.build, "123-456"); XCTAssertEqual(ack.v, PtyProtocol.version); XCTAssertGreaterThan(ack.pid, 1)
        XCTAssertEqual(PtyBuild.identify(path: "/nao/existe"), "0-0")
        XCTAssertNotEqual(PtyBuild.current, "0-0")
    }

    func testEncerrarSemForceRecusaComTerminalVivoEComForceMataTudoESai() throws {
        let done = expectation(description: "ptyd saiu")
        daemon.onShutdown = { done.fulfill() }
        let s = try spawn("sleep 30")
        XCTAssertFalse(client.shutdown(force: false), "com terminal vivo, sem force, recusa")
        XCTAssertNotNil(client.list())
        XCTAssertTrue(client.shutdown(force: true))
        wait(for: [done], timeout: 5)
        XCTAssertNil(client.list(), "o socket foi fechado")
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, kill(s.pid, 0) == 0 { runLoop(0.05) }
        XCTAssertNotEqual(kill(s.pid, 0), 0, "o terminal foi morto junto")
    }

    func testEncerrarSemForceFuncionaQuandoNaoHaTerminais() throws {
        let done = expectation(description: "ptyd saiu")
        daemon.onShutdown = { done.fulfill() }
        XCTAssertTrue(client.shutdown(force: false))
        wait(for: [done], timeout: 5)
    }

    func testSegundoDaemonNaMesmaPastaNaoSobe() {
        let other = PtyDaemon(dataDir: dir)
        XCTAssertEqual(other.start(), .alreadyRunning)
    }

    func testSocketSoDoUsuarioEPastaPrivada() throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: daemon.socketPath)
        XCTAssertEqual((attrs[.posixPermissions] as? Int ?? 0) & 0o077, 0)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: (daemon.socketPath as NSString).deletingLastPathComponent)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? Int ?? 0) & 0o077, 0)
    }

    func testClienteLentoNaoTravaOTerminal() throws {
        let s = try spawn("yes abcdefghijklmnopqrstuvwxyz | head -c 20000000; echo FIM-DO-FLUXO; sleep 30")
        let (st, _) = try XCTUnwrap(client.attach(id: s.id, replay: false, cols: 80, rows: 24))
        _ = st                                                                    // nunca lê: o socket enche e o daemon desconecta este cliente
        runLoop(1.5)
        let list = try XCTUnwrap(client.list())
        XCTAssertEqual(list.first?.attached, 0, "o cliente que não lê foi desligado")
        let (again, _) = try XCTUnwrap(client.attach(id: s.id, replay: true, cols: 80, rows: 24))
        var text = ""
        again.onData = { text += String(decoding: $0, as: UTF8.self) }; again.start()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !text.contains("FIM-DO-FLUXO") { runLoop(0.05) }
        XCTAssertTrue(text.contains("FIM-DO-FLUXO"), "o terminal terminou o trabalho e o anel guardou o fim")
        again.close(); st.close(); client.kill(id: s.id, forget: true)
    }

    func testOciosoSemTerminaisEncerra() {
        let d2dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptyd2-\(UUID().uuidString)")
        let d2 = PtyDaemon(dataDir: d2dir)
        d2.idleLimit = 0
        let done = expectation(description: "encerrou")
        d2.onShutdown = { done.fulfill() }
        XCTAssertEqual(d2.start(), .started)
        d2.forceHousekeepingForTests()
        wait(for: [done], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: d2.socketPath))
        try? FileManager.default.removeItem(at: d2dir)
    }

    func testCaminhoLongoDeSocketVaiParaTmp() {
        let long = URL(fileURLWithPath: "/private/tmp/" + String(repeating: "a", count: 120))
        let p = PtyPaths.socketPath(dataDir: long)
        XCTAssertTrue(p.hasPrefix("/tmp/filchr-pty-")); XCTAssertLessThan(p.utf8.count, 100)
        XCTAssertEqual(PtyPaths.socketPath(dataDir: URL(fileURLWithPath: "/Users/x/.filchr")), "/Users/x/.filchr/pty/ptyd-1.sock")
    }
}

/// O terminal do app ligado ao ptyd: abrir, "fechar o app", reabrir adotando o mesmo terminal e encerrar de vez.
@MainActor
final class PersistentTerminalTests: XCTestCase {
    private var dir: URL!
    private var daemon: PtyDaemon!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptyt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        daemon = PtyDaemon(dataDir: dir)
        XCTAssertEqual(daemon.start(), .started)
        TerminalSession.persistenceEnabled = { true }
        TerminalSession.adoptOrphans = false
        TerminalSession.ptyClient = { [dir] in PtyClient(dataDir: dir!, launch: { _ in false }) }
    }
    override func tearDown() async throws {
        TerminalSession.persistenceEnabled = { Preferences.shared.settings.persistentTerminals }
        TerminalSession.adoptOrphans = false
        TerminalSession.ptyClient = { PtyClient() }
        daemon.stop(); try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(atPath: (daemon.socketPath as NSString).deletingLastPathComponent)
    }

    private let env = ["SHELL": "/bin/sh", "PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]
    private func wait(_ s: TimeInterval = 5, until cond: () -> Bool) { let d = Date().addingTimeInterval(s); while Date() < d, !cond() { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) } }

    func testTerminalNovoVaiParaOPtydEReaparecePoisDeFecharOApp() throws {
        let a = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)
        XCTAssertTrue(a.isPersistent)
        let client = PtyClient(dataDir: dir, launch: { _ in false })
        XCTAssertEqual(client.list()?.count, 1); XCTAssertEqual(a.shellPid, client.list()?.first?.pid)
        a.send("echo marca-persistente-42\r")
        wait { a.screenText.contains("marca-persistente-42") }
        XCTAssertTrue(a.screenText.contains("marca-persistente-42"))

        a.detachPersistent()                                                 // "fechar o app"
        wait { client.list()?.first?.attached == 0 }
        TerminalSession.adoptOrphans = true                                  // "abrir o app": a restauração adota
        let b = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)      // "abrir o app": adota o órfão da mesma pasta
        XCTAssertTrue(b.isPersistent); XCTAssertEqual(client.list()?.count, 1, "não abriu um segundo terminal")
        XCTAssertEqual(b.shellPid, a.shellPid)
        wait { b.screenText.contains("marca-persistente-42") }
        XCTAssertTrue(b.screenText.contains("marca-persistente-42"), "a tela voltou com o que já tinha")
        b.send("echo depois-de-voltar\r")
        wait { b.screenText.contains("depois-de-voltar") }
        XCTAssertTrue(b.screenText.contains("depois-de-voltar"))

        b.terminate()                                                        // fechar o terminal de vez
        wait(8) { client.list()?.isEmpty == true }
        XCTAssertEqual(client.list()?.isEmpty, true)
    }

    func testEstaOcupadoEnquantoRodaUmComandoEPastaDiferenteNaoAdota() throws {
        let a = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)
        XCTAssertFalse(a.isBusy)
        a.send("sleep 30\r")
        wait { a.isBusy }
        XCTAssertTrue(a.isBusy)
        a.detachPersistent()
        TerminalSession.adoptOrphans = true
        let other = TerminalSession(kind: .shell, directory: NSTemporaryDirectory(), command: nil, environment: env)
        XCTAssertNotEqual(other.shellPid, a.shellPid)                         // outra pasta: terminal novo
        XCTAssertEqual(PtyClient(dataDir: dir, launch: { _ in false }).list()?.count, 2)
        other.terminate()
        PtyClient(dataDir: dir, launch: { _ in false }).kill(id: PtyClient(dataDir: dir, launch: { _ in false }).list()?.first { $0.pid == a.shellPid }?.id ?? "", forget: true)
    }

    func testAdotarUsaOTamanhoDoTerminalAntesDoReplay() throws {
        let client = PtyClient(dataDir: dir, launch: { _ in false })
        // um terminal que já existia no ptyd com uma janela larga (132x40), escrevendo uma linha do tamanho dela
        let spawned = try XCTUnwrap(client.spawn(.init(kind: "shell", cwd: "/tmp", exe: "/bin/sh", args: ["/bin/sh", "-c", "printf '%0130d\\n' 0; sleep 30"], env: ["PATH=/usr/bin:/bin"], cols: 132, rows: 40)))
        TerminalSession.adoptOrphans = true
        let s = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)
        XCTAssertEqual(PtyClient(dataDir: dir, launch: { _ in false }).list()?.count, 1, "adotou o existente")
        XCTAssertEqual(s.shellPid, spawned.pid)
        XCTAssertEqual(s.view.terminal.cols, 132); XCTAssertEqual(s.view.terminal.rows, 40, "a view assumiu o tamanho do terminal antes do replay")
        wait { s.screenText.contains(String(repeating: "0", count: 130)) }
        XCTAssertTrue(s.screenText.contains(String(repeating: "0", count: 130)))
        XCTAssertEqual(PtyClient(dataDir: dir, launch: { _ in false }).list()?.first?.cols, 132, "o ptyd não foi redimensionado para o padrão ao anexar")
        s.terminate()
    }

    func testSemOAjusteTudoContinuaLocal() {
        TerminalSession.persistenceEnabled = { false }
        let s = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)
        let c = TerminalSession(kind: .claude, directory: "/tmp", command: "exec /usr/bin/true", environment: env)
        XCTAssertFalse(s.isPersistent); XCTAssertFalse(c.isPersistent)
        s.terminate()
        XCTAssertEqual(PtyClient(dataDir: dir, launch: { _ in false }).list()?.count, 0)
    }

    func testTerminalAbertoPeloUsuarioNuncaAdotaOrfaoMesmoNaMesmaPasta() throws {
        let a = TerminalSession(kind: .claude, directory: "/tmp", command: "exec sleep 30", environment: env)
        a.detachPersistent()
        let b = TerminalSession(kind: .claude, directory: "/tmp", command: "exec sleep 30", environment: env)      // adoptOrphans desligado: é uma conversa nova
        XCTAssertNotEqual(a.shellPid, b.shellPid)
        XCTAssertEqual(PtyClient(dataDir: dir, launch: { _ in false }).list()?.count, 2)
        let client = PtyClient(dataDir: dir, launch: { _ in false })
        client.list()?.forEach { client.kill(id: $0.id, forget: true) }
    }

    func testClaudeFicaPersistenteEReabreAdotadoPedindoORedesenho() throws {
        let cmd = "exec /usr/bin/perl -e '$SIG{WINCH}=sub{print qq(GOT-WINCH\\n)}; $|=1; print qq(claude-de-mentira\\n); sleep 1 while 1'"
        let a = TerminalSession(kind: .claude, directory: "/tmp", command: cmd, environment: env)
        XCTAssertTrue(a.isPersistent)
        let client = PtyClient(dataDir: dir, launch: { _ in false })
        XCTAssertEqual(client.list()?.first?.kind, "claude")
        wait { a.screenText.contains("claude-de-mentira") }
        XCTAssertFalse(a.screenText.contains("GOT-WINCH"))
        a.detachPersistent()
        wait { client.list()?.first?.attached == 0 }
        TerminalSession.adoptOrphans = true
        let b = TerminalSession(kind: .claude, directory: "/tmp", command: "exec claude --resume x", environment: env)      // o comando é ignorado ao adotar
        XCTAssertEqual(b.shellPid, a.shellPid); XCTAssertEqual(client.list()?.count, 1)
        wait { b.screenText.contains("GOT-WINCH") }
        XCTAssertTrue(b.screenText.contains("claude-de-mentira"), "o replay trouxe o que já estava na tela")
        XCTAssertTrue(b.screenText.contains("GOT-WINCH"), "o reanexar mandou SIGWINCH para o Claude redesenhar. TELA: \(b.screenText.prefix(300))")
        b.terminate()
        wait(8) { client.list()?.isEmpty == true }
        XCTAssertEqual(client.list()?.isEmpty, true)
    }

    func testSemDaemonCaiParaTerminalLocal() {
        daemon.stop()
        TerminalSession.ptyClient = { [dir] in PtyClient(dataDir: dir!, launch: { _ in false }) }
        let s = TerminalSession(kind: .shell, directory: "/tmp", command: nil, environment: env)
        XCTAssertFalse(s.isPersistent)
        s.terminate()
    }
}

/// O `Filchr ptyd` de verdade, como processo separado e solto de quem o iniciou.
final class PtydProcessTests: XCTestCase {
    func testProcessoRealSobeSolto_AtendeEEncerraPorOciosidade() throws {
        let exe = Bundle(for: PtydProcessTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Filchr").path
        guard FileManager.default.isExecutableFile(atPath: exe) else { throw XCTSkip("binário Filchr não está ao lado do xctest") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptydp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let client = PtyClient(dataDir: dir, launch: { PtyClient.launchDetached(dataDir: $0, executable: exe) })
        defer { try? FileManager.default.removeItem(atPath: (PtyPaths.socketPath(dataDir: dir) as NSString).deletingLastPathComponent) }
        XCTAssertTrue(client.ensureRunning(timeout: 8), "ligou o ptyd sob demanda")
        let s = try XCTUnwrap(client.spawn(.init(kind: "shell", cwd: "/tmp", exe: "/bin/sh", args: ["/bin/sh", "-c", "sleep 60"], env: ["PATH=/usr/bin:/bin"], cols: 80, rows: 24)))
        let log = try String(contentsOfFile: PtyPaths.logPath(dataDir: dir), encoding: .utf8)
        let daemonPid = Int32(log.components(separatedBy: "pid=").dropFirst().first?.split(separator: " ").first ?? "") ?? 0
        XCTAssertGreaterThan(daemonPid, 1)
        XCTAssertNotEqual(getsid(daemonPid), getsid(0), "sessão própria: não morre junto com quem o iniciou")
        XCTAssertEqual(getppid_of(s.pid), daemonPid, "o terminal é filho do ptyd, não do app")
        XCTAssertEqual(client.list()?.first?.id, s.id)
        client.kill(id: s.id, forget: true)
        kill(daemonPid, SIGTERM)
    }

    private func getppid_of(_ pid: Int32) -> Int32 {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return -1 }
        return Int32(info.pbi_ppid)
    }
}

import XCTest
@testable import Filchr

final class PtyAttachCommandTests: XCTestCase {
    func testPedidoDeAberturaUsaOShellDeLoginComExecEPastaAtual() {
        let r = PtyAttachCommand.spawnRequest(claude: "claude", args: ["--mcp-config", "/x/mcp.json", "--resume", "it's"], cwd: "/proj", env: ["SHELL": "/bin/zsh", "PATH": "/usr/bin", "TERM": "xterm-kitty"], cols: 120, rows: 40)
        XCTAssertEqual(r.kind, "claude"); XCTAssertEqual(r.cwd, "/proj"); XCTAssertEqual(r.exe, "/bin/zsh")
        XCTAssertEqual(r.args, ["/bin/zsh", "-l", "-i", "-c", "exec 'claude' '--mcp-config' '/x/mcp.json' '--resume' 'it'\\''s'"])
        XCTAssertEqual(r.cols, 120); XCTAssertEqual(r.rows, 40)
        XCTAssertTrue(r.env.contains("TERM=xterm-kitty"), "mantém o TERM do terminal de quem digitou")
    }

    func testAmbienteSemVariaveisDeOutroClaudeMasComAsDoOrca() {
        let e = PtyAttachCommand.cleanEnvironment(["CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_PID": "5", "CLAUDE_EFFORT": "x", "ORCA_TERMINAL_HANDLE": "h", "__CFBundleIdentifier": "com.apple.Terminal", "PATH": "/bin"])
        XCTAssertEqual(Set(e.keys), ["ORCA_TERMINAL_HANDLE", "__CFBundleIdentifier", "PATH"])
        let r = PtyAttachCommand.spawnRequest(claude: "c", args: [], cwd: "/", env: ["PATH": "/bin"], cols: 80, rows: 24)
        XCTAssertTrue(r.env.contains("TERM=xterm-256color")); XCTAssertEqual(r.exe, "/bin/zsh")
    }

    func testTextoDeQuemAssumiu() {
        XCTAssertEqual(PtyAttachCommand.takenOverText("app"), "pelo Filchr")
        XCTAssertEqual(PtyAttachCommand.takenOverText("cli"), "por outro terminal")
        XCTAssertEqual(PtyAttachCommand.takenOverText(nil), "por outro terminal")
    }

    func testListaLegivelDeConversas() {
        let l = PtyAttachCommand.describe([
            .init(id: "ab12", pid: 1, kind: "claude", cwd: NSHomeDirectory() + "/proj", cols: 80, rows: 24, startedAt: 0, attached: 1, exitCode: nil, attachedBy: "cli"),
            .init(id: "cd34", pid: 2, kind: "shell", cwd: "/tmp", cols: 80, rows: 24, startedAt: 0, attached: 0, exitCode: nil, attachedBy: nil)])
        XCTAssertTrue(l.contains("ab12  Claude    ~/proj  (em outro terminal)"), l); XCTAssertTrue(l.contains("cd34  terminal  /tmp  (em segundo plano)"), l)
    }
}

/// O relay (teclas, tela, soltar, assumir, sair) ligado a um ptyd de verdade, com pipes no lugar do terminal.
final class PtyAttachRelayTests: XCTestCase {
    private var dir: URL!, daemon: PtyDaemon!, client: PtyClient!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptyr-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        daemon = PtyDaemon(dataDir: dir); daemon.onShutdown = {}
        XCTAssertEqual(daemon.start(), .started)
        client = PtyClient(dataDir: dir, launch: { _ in false })
    }
    override func tearDown() { daemon.stop(); try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(atPath: (daemon.socketPath as NSString).deletingLastPathComponent) }

    private func spawn(_ script: String, kind: String = "claude") throws -> PtyProtocol.Spawned {
        try XCTUnwrap(client.spawn(.init(kind: kind, cwd: "/tmp", exe: "/bin/sh", args: ["/bin/sh", "-c", script], env: ["PATH=/usr/bin:/bin"], cols: 80, rows: 24)))
    }
    private func run(_ s: TimeInterval = 5, until c: () -> Bool) { let d = Date().addingTimeInterval(s); while Date() < d, !c() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }

    /// Um "terminal": o relay lê as teclas de `keys` e escreve a tela em `screen`.
    private struct FakeTTY { var keysW: Int32; var screenR: Int32; var relay: PtyAttachRelay }
    private func attach(_ id: String, replay: Bool = false, by: String = "cli", ended: @escaping (PtyAttachRelay.End) -> Void) throws -> FakeTTY {
        var k: [Int32] = [0, 0], s: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&k), 0); XCTAssertEqual(pipe(&s), 0)
        _ = fcntl(s[0], F_SETFL, O_NONBLOCK)
        let (stream, _) = try XCTUnwrap(client.attach(id: id, replay: replay, cols: 80, rows: 24, client: by))
        let relay = PtyAttachRelay(stream: stream, input: k[0], output: s[1])
        relay.closeReason = { [client] in client!.status(id: id)?.alive == true ? .takenOver : .lost }
        relay.onEnd = ended
        relay.start()
        return FakeTTY(keysW: k[1], screenR: s[0], relay: relay)
    }
    private func screen(_ t: FakeTTY, into text: inout String) {
        var buf = [UInt8](repeating: 0, count: 8192)
        while true { let n = read(t.screenR, &buf, buf.count); if n > 0 { text += String(decoding: buf[0..<n], as: UTF8.self) } else { break } }
    }
    private func type(_ t: FakeTTY, _ s: String) { _ = Array(s.utf8).withUnsafeBytes { write(t.keysW, $0.baseAddress!, s.utf8.count) } }

    func testTeclasChegamAoProcessoEATelaMostraAResposta() throws {
        let sp = try spawn("stty -echo; while read l; do echo resp-$l; done")
        var end: PtyAttachRelay.End?
        let t = try attach(sp.id) { end = $0 }
        var text = ""
        type(t, "ola\r")
        run { self.screen(t, into: &text); return text.contains("resp-ola") }
        XCTAssertTrue(text.contains("resp-ola"), text)
        XCTAssertNil(end)
        t.relay.resize(cols: 100, rows: 30)
        run { self.client.list()?.first?.cols == 100 }
        XCTAssertEqual(client.list()?.first?.cols, 100)
        XCTAssertEqual(client.list()?.first?.attachedBy, "cli")
        client.kill(id: sp.id, forget: true)
    }

    func testCtrlBarraSoltaSemEncerrarAConversa() throws {
        let sp = try spawn("sleep 30")
        var end: PtyAttachRelay.End?
        let t = try attach(sp.id) { end = $0 }
        type(t, "\u{1C}")
        run { end != nil }
        XCTAssertEqual(end, .detached)
        run { self.client.list()?.first?.attached == 0 }
        XCTAssertEqual(client.list()?.first?.attached, 0); XCTAssertNil(client.list()?.first?.attachedBy)
        XCTAssertNotNil(client.status(id: sp.id)?.alive == true ? true : nil, "a conversa segue viva")
        client.kill(id: sp.id, forget: true)
    }

    func testTeclasAntesDoCtrlBarraSaemEAsDepoisNao() throws {
        let sp = try spawn("stty -echo; read a; echo got-$a; sleep 30")
        var end: PtyAttachRelay.End?
        let t = try attach(sp.id) { end = $0 }
        var text = ""
        type(t, "xy\u{1C}zz\r")
        run { end != nil }
        XCTAssertEqual(end, .detached)
        let (viewer, _) = try XCTUnwrap(client.attach(id: sp.id, replay: false, cols: 80, rows: 24, client: "cli"))
        viewer.onData = { text += String(decoding: $0, as: UTF8.self) }; viewer.start()
        run(1) { false }
        XCTAssertFalse(text.contains("got-xyzz"), "o que veio depois do Ctrl-\\\\ não foi enviado")
        viewer.close(); client.kill(id: sp.id, forget: true)
    }

    func testOutroClienteAssumirAvisaOPrimeiro() throws {
        let sp = try spawn("sleep 30")
        var end: PtyAttachRelay.End?
        let t = try attach(sp.id) { end = $0 }
        _ = t
        let (app, _) = try XCTUnwrap(client.attach(id: sp.id, replay: true, cols: 0, rows: 0, client: "app"))
        run { end != nil }
        XCTAssertEqual(end, .takenOver, "o terminal de fora vê que o Filchr assumiu")
        XCTAssertEqual(client.list()?.first?.attachedBy, "app")
        app.close(); client.kill(id: sp.id, forget: true)
    }

    func testProcessoQueSaiTrazOCodigo() throws {
        let sp = try spawn("echo fim; exit 3")
        var end: PtyAttachRelay.End?
        let t = try attach(sp.id, replay: true) { end = $0 }
        run { end != nil }
        withExtendedLifetime(t) {}
        XCTAssertEqual(end, .exited(3))
        client.kill(id: sp.id, forget: true)
    }

    func testDaemonQueCaiViraConexaoPerdida() throws {
        let sp = try spawn("sleep 30")
        var end: PtyAttachRelay.End?
        let t = try attach(sp.id) { end = $0 }
        daemon.stop()
        run { end != nil }
        withExtendedLifetime(t) {}
        XCTAssertEqual(end, .lost)
    }
}

final class PtyAttachedByTests: XCTestCase {
    func testDaemonSabeQuemEstaAnexado() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptyab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let d = PtyDaemon(dataDir: dir); d.onShutdown = {}
        XCTAssertEqual(d.start(), .started)
        defer { d.stop(); try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(atPath: (d.socketPath as NSString).deletingLastPathComponent) }
        let c = PtyClient(dataDir: dir, launch: { _ in false })
        let sp = try XCTUnwrap(c.spawn(.init(kind: "claude", cwd: "/tmp", exe: "/bin/sh", args: ["/bin/sh", "-c", "sleep 30"], env: ["PATH=/usr/bin:/bin"], cols: 80, rows: 24)))
        XCTAssertNil(c.list()?.first?.attachedBy)
        let (cli, _) = try XCTUnwrap(c.attach(id: sp.id, replay: false, cols: 80, rows: 24, client: "cli"))
        XCTAssertEqual(c.list()?.first?.attachedBy, "cli")
        let (app, _) = try XCTUnwrap(c.attach(id: sp.id, replay: false, cols: 80, rows: 24))          // o padrão é "app"
        XCTAssertEqual(c.list()?.first?.attachedBy, "app"); XCTAssertEqual(c.list()?.first?.attached, 1)
        cli.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(c.list()?.first?.attachedBy, "app", "o cliente derrubado saindo não apaga quem assumiu")
        app.close()
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, c.list()?.first?.attached != 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(c.list()?.first?.attachedBy)
        c.kill(id: sp.id, forget: true)
    }
}

import Foundation
import Darwin

/// A ponte entre um terminal de verdade (teclado e tela de quem digitou o comando) e uma conversa que vive no ptyd. O núcleo recebe os descritores,
/// então os testes usam pipes em vez de um terminal.
/// Teclas vão para o ptyd; a saída do ptyd vai para a tela; o Ctrl-\ (0x1C) solta a conversa sem encerrá-la.
final class PtyAttachRelay {
    enum End: Equatable { case exited(Int32?), takenOver, detached, lost }
    static let detachByte: UInt8 = 0x1C

    private let stream: PtyStream
    private let input: Int32, output: Int32
    /// Quando a conexão cai sem a conversa ter saído: outro cliente assumiu, ou o ptyd se foi. Quem chama decide (pergunta ao ptyd).
    var closeReason: () -> End = { .takenOver }
    var onEnd: ((End) -> Void)?
    private var ended = false

    init(stream: PtyStream, input: Int32, output: Int32) { self.stream = stream; self.input = input; self.output = output }

    func start() {
        stream.onData = { [weak self] d in self?.show(d) }
        stream.onExit = { [weak self] code in self?.finish(.exited(code)) }
        stream.onClose = { [weak self] in guard let self else { return }; self.finish(self.closeReason()) }
        stream.start()
        Thread.detachNewThread { [weak self] in self?.pumpKeys() }
    }

    func resize(cols: Int, rows: Int) { stream.resize(cols: cols, rows: rows) }

    private func show(_ d: Data) {
        d.withUnsafeBytes { raw in
            var off = 0
            while off < d.count {
                let n = write(output, raw.baseAddress! + off, d.count - off)
                if n > 0 { off += n } else if n < 0, errno == EINTR { continue } else { return }
            }
        }
    }

    private func pumpKeys() {
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(input, &buf, buf.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return }
            if let i = buf[0..<n].firstIndex(of: Self.detachByte) {
                if i > 0 { stream.input(buf[0..<i]) }
                DispatchQueue.main.async { self.finish(.detached) }
                return
            }
            stream.input(buf[0..<n])
        }
    }

    private func finish(_ end: End) {
        guard !ended else { return }
        ended = true
        stream.close()
        onEnd?(end)
    }
}

/// O terminal do usuário em modo cru (cada tecla vai direto, sem eco nem edição de linha) e a volta ao normal.
struct RawTerminal {
    private let saved: termios
    static func enter(fd: Int32 = STDIN_FILENO) -> RawTerminal? {
        var t = termios()
        guard isatty(fd) != 0, tcgetattr(fd, &t) == 0 else { return nil }
        let raw = RawTerminal(saved: t)
        cfmakeraw(&t)
        guard tcsetattr(fd, TCSANOW, &t) == 0 else { return nil }
        return raw
    }
    func restore(fd: Int32 = STDIN_FILENO) { var t = saved; tcsetattr(fd, TCSANOW, &t) }
    static func size(fd: Int32 = STDOUT_FILENO) -> (cols: Int, rows: Int) {
        var w = winsize()
        guard ioctl(fd, TIOCGWINSZ, &w) == 0, w.ws_col > 1, w.ws_row > 1 else { return (80, 24) }
        return (Int(w.ws_col), Int(w.ws_row))
    }
}

/// `Filchr claude` (com a persistência ligada) e `Filchr attach`: a conversa vive no ptyd e este terminal é só uma janela para ela.
enum PtyAttachCommand {
    nonisolated(unsafe) private static var winchSource: DispatchSourceSignal?

    /// Variáveis de um Claude que roda dentro de outro confundem o novo. As do Orca ficam: o envio por teclas do Orca cai neste terminal e segue para a conversa.
    static func cleanEnvironment(_ base: [String: String]) -> [String: String] {
        base.filter { key, _ in !(key.hasPrefix("CLAUDE_CODE_") || ["CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDECODE"].contains(key)) }
    }

    /// O pedido ao ptyd para abrir o Claude: o shell de login do usuário roda `exec <claude> <args>` (para achar o PATH dele), na pasta atual.
    static func spawnRequest(claude: String, args: [String], cwd: String, env: [String: String], cols: Int, rows: Int) -> PtyProtocol.SpawnRequest {
        var e = cleanEnvironment(env)
        e["TERM"] = e["TERM"] ?? "xterm-256color"; e["COLORTERM"] = e["COLORTERM"] ?? "truecolor"
        let shell = e["SHELL"] ?? "/bin/zsh"
        let command = "exec " + ([claude] + args).map(LaunchScript.quote).joined(separator: " ")
        return .init(kind: "claude", cwd: cwd, exe: shell, args: [shell, "-l", "-i", "-c", command], env: e.map { "\($0.key)=\($0.value)" }, cols: cols, rows: rows)
    }

    /// Vale a pena usar o ptyd? Persistência ligada em Ajustes, terminal de verdade nas duas pontas e sem `FILCHR_NO_PTY`.
    static func shouldUsePtyd() -> Bool {
        guard Legacy.env("NO_PTY") == nil, isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else { return false }
        if Legacy.env("PTY") == "1" { return true }          // para testar sem mexer nos Ajustes
        return MainActor.assumeIsolated { Preferences.shared.settings.persistentTerminals }
    }

    /// Abre o Claude no ptyd e prende este terminal a ele. Só volta (false) se não deu para usar o ptyd: quem chamou segue com o jeito de sempre.
    static func startClaude(claudeArgs: [String], client: PtyClient = PtyClient()) -> Bool {
        guard client.ensureRunning() else { return false }
        let size = RawTerminal.size()
        let claude = Legacy.env("CLAUDE") ?? "claude"
        let req = spawnRequest(claude: claude, args: claudeArgs, cwd: FileManager.default.currentDirectoryPath, env: ProcessInfo.processInfo.environment, cols: size.cols, rows: size.rows)
        guard let spawned = client.spawn(req) else { return false }
        guard attachAndRun(client: client, id: spawned.id, replay: false, announce: false) else { client.kill(id: spawned.id, forget: true); return false }
        dispatchMain()
    }

    /// `Filchr attach [id]`.
    static func runAttach(args: [String], client: PtyClient = PtyClient()) -> Never {
        func fail(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }
        guard client.ack() != nil, let all = client.list() else { fail("O ptyd não está rodando: não há conversa em segundo plano. Abra uma com `Filchr claude` (com a persistência ligada nos Ajustes).") }
        let alive = all.filter { $0.exitCode == nil }
        guard !alive.isEmpty else { fail("Nenhuma conversa viva no ptyd.") }
        let chosen: PtyProtocol.SessionInfo
        if let want = args.first {
            let hits = alive.filter { $0.id.hasPrefix(want) }
            guard hits.count == 1 else { fail(hits.isEmpty ? "Nenhuma conversa com id \(want). Rode `Filchr attach` para ver a lista." : "Mais de uma conversa com o id \(want).") }
            chosen = hits[0]
        } else if alive.count == 1 { chosen = alive[0] }
        else { fail("Há \(alive.count) conversas. Escolha uma com `Filchr attach <id>`:\n" + describe(alive)) }
        guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else { fail("`Filchr attach` precisa de um terminal.") }
        guard attachAndRun(client: client, id: chosen.id, replay: true, announce: true) else { fail("Não consegui anexar à conversa \(chosen.id).") }
        dispatchMain()
    }

    static func takenOverText(_ taker: String?) -> String { taker == "app" ? "pelo Filchr" : "por outro terminal" }

    /// A lista legível das conversas do ptyd, uma por linha.
    static func describe(_ list: [PtyProtocol.SessionInfo]) -> String {
        list.map { s in
            let who = s.attachedBy == "app" ? "no Filchr" : s.attachedBy == "cli" ? "em outro terminal" : "em segundo plano"
            return "  \(s.id)  \(s.kind == "claude" ? "Claude  " : "terminal")  \((s.cwd as NSString).abbreviatingWithTildeInPath)  (\(who))"
        }.joined(separator: "\n")
    }

    /// Anexa, entra em modo cru e liga o relay. Não volta enquanto a conversa estiver anexada: ao terminar, restaura o terminal, avisa e sai.
    private static func attachAndRun(client: PtyClient, id: String, replay: Bool, announce: Bool) -> Bool {
        let size = RawTerminal.size()
        guard let (stream, _) = client.attach(id: id, replay: replay, cols: size.cols, rows: size.rows, client: "cli"), let raw = RawTerminal.enter() else { return false }
        let relay = PtyAttachRelay(stream: stream, input: STDIN_FILENO, output: STDOUT_FILENO)
        var taker: String?
        relay.closeReason = {
            guard client.status(id: id)?.alive == true else { return .lost }
            taker = client.list()?.first { $0.id == id }?.attachedBy          // quem assumiu: o Filchr ("app") ou outro terminal ("cli")
            return .takenOver
        }
        relay.onEnd = { end in
            raw.restore()
            switch end {
            case .exited(let code): exit(code.map { $0 & 0xFF } ?? 0)
            case .takenOver: print("\n[Esta conversa foi assumida \(takenOverText(taker)). Para voltar a ela aqui: Filchr attach \(id)]"); exit(0)
            case .detached: print("\n[Desanexado. A conversa segue rodando. Para voltar: Filchr attach \(id)]"); exit(0)
            case .lost: print("\n[A conexão com o ptyd se perdeu.]"); exit(1)
            }
        }
        signal(SIGWINCH, SIG_IGN)
        let winch = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .main)
        winch.setEventHandler { let s = RawTerminal.size(); relay.resize(cols: s.cols, rows: s.rows) }
        winch.resume()
        relay.start()
        winchSource = winch      // vive enquanto o processo viver
        return true
    }
}

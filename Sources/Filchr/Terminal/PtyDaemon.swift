import Foundation
import Darwin
import SwiftTerm

/// Onde ficam o socket e o trava do ptyd. O socket Unix tem limite de ~104 caracteres no caminho: com uma pasta de dados comprida
/// (testes, pastas de trabalho aninhadas) o socket vai para `/tmp/filchr-pty-<uid>-<hash>/`, uma pasta só do usuário.
enum PtyPaths {
    static func socketPath(dataDir: URL, uid: uid_t = getuid()) -> String {
        let direct = dataDir.appendingPathComponent("pty/ptyd-\(PtyProtocol.version).sock").path
        if direct.utf8.count < 100 { return direct }
        var h: UInt64 = 0xcbf29ce484222325
        for b in dataDir.path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "/tmp/filchr-pty-\(uid)-\(String(h, radix: 16))/ptyd-\(PtyProtocol.version).sock"
    }
    static func lockPath(dataDir: URL) -> String { dataDir.appendingPathComponent("pty/ptyd.lock").path }
    static func logPath(dataDir: URL) -> String { dataDir.appendingPathComponent("logs/ptyd.log").path }
}

/// O dono dos terminais persistentes (`Filchr ptyd`). Roda sem interface, solto do app: fechar ou atualizar o Filchr não derruba o que roda aqui.
/// Cada terminal é um PTY com um anel de saída de 2 MB; o app se anexa por um socket Unix, recebe o anel de volta e segue ao vivo.
/// Regras: o shell nunca espera pelo app (cliente lento é desconectado, o anel sobrescreve); só o mesmo usuário conecta;
/// sem terminais e sem app por 10 min o processo sai; terminal sem ninguém anexado por 24 h é encerrado.
final class PtyDaemon {
    static let idleSeconds: TimeInterval = 600
    static let orphanSeconds: TimeInterval = 24 * 3600
    static let exitedKeepSeconds: TimeInterval = 600
    static let maxPeerBacklog = 4 * 1024 * 1024

    enum StartResult: Equatable { case started, alreadyRunning, failed(String) }

    let dataDir: URL
    let socketPath: String
    private let q = DispatchQueue(label: "filchr.ptyd")
    private var listenFD: Int32 = -1
    private var lockFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var sessions: [String: Session] = [:]
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var idleSince = Date()
    var idleLimit = PtyDaemon.idleSeconds
    /// O identificador do código que roda aqui, devolvido no hello (o app compara com o dele). Trocável nos testes.
    var build = PtyBuild.current
    var onShutdown: () -> Void = { exit(0) }

    init(dataDir: URL) { self.dataDir = dataDir; socketPath = PtyPaths.socketPath(dataDir: dataDir) }

    // MARK: sessão e conexão

    final class Session {
        let id: String, kind: String, cwd: String, startedAt = Date()
        var pid: pid_t = 0, master: Int32 = -1, cols: Int, rows: Int
        var ring = PtyRing()
        var exitCode: Int32?, exitedAt: Date?, forgetOnExit = false
        var lastDetachAt = Date()
        var readSource: DispatchSourceRead?, procSource: DispatchSourceProcess?
        var attached: [Peer] = []
        var attachedBy: String?
        var exited: Bool { exitedAt != nil }
        init(id: String, kind: String, cwd: String, cols: Int, rows: Int) { self.id = id; self.kind = kind; self.cwd = cwd; self.cols = cols; self.rows = rows }
    }

    final class Peer {
        let fd: Int32
        let writeQueue: DispatchQueue
        private let lock = NSLock()
        private var pending = 0
        private var dead = false
        var greeted = false
        var session: Session?
        init(fd: Int32) { self.fd = fd; writeQueue = DispatchQueue(label: "filchr.ptyd.peer.\(fd)") }

        var isDead: Bool { lock.lock(); defer { lock.unlock() }; return dead }

        /// Enfileira e escreve fora da fila principal. Backlog acima do limite: o cliente é lento demais, é desconectado (o terminal segue).
        @discardableResult func send(_ f: PtyFrame) -> Bool {
            let data = PtyFrameCodec.encode(f)
            lock.lock()
            if dead || pending + data.count > PtyDaemon.maxPeerBacklog { let was = dead; lock.unlock(); if !was { close() }; return false }
            pending += data.count; lock.unlock()
            writeQueue.async { [self] in
                defer { lock.lock(); pending -= data.count; lock.unlock() }
                if isDead { return }
                var off = 0
                data.withUnsafeBytes { raw in
                    while off < data.count {
                        let n = write(fd, raw.baseAddress! + off, data.count - off)
                        if n > 0 { off += n } else if n < 0, errno == EINTR { continue } else { break }
                    }
                }
                if off < data.count { close() }
            }
            return true
        }

        func close() {
            lock.lock(); let was = dead; dead = true; lock.unlock()
            if !was { shutdown(fd, SHUT_RDWR) }
        }
    }

    // MARK: ligar e desligar

    func start() -> StartResult {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dataDir.appendingPathComponent("pty"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: dataDir.appendingPathComponent("logs"), withIntermediateDirectories: true)
            let sockDir = (socketPath as NSString).deletingLastPathComponent
            try fm.createDirectory(atPath: sockDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { return .failed("pasta: \(error.localizedDescription)") }

        lockFD = open(PtyPaths.lockPath(dataDir: dataDir), O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { return .failed("trava") }
        if flock(lockFD, LOCK_EX | LOCK_NB) != 0 { close(lockFD); lockFD = -1; return .alreadyRunning }

        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failed("socket") }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        guard socketPath.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); return .failed("caminho do socket comprido demais") }
        withUnsafeMutablePointer(to: &addr.sun_path) { p in p.withMemoryRebound(to: CChar.self, capacity: 104) { _ = strlcpy($0, socketPath, 104) } }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        guard bound == 0 else { close(fd); return .failed("bind: \(String(cString: strerror(errno)))") }
        chmod(socketPath, 0o600)
        guard listen(fd, 16) == 0 else { close(fd); return .failed("listen") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC); _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        listenFD = fd

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: q)
        src.setEventHandler { [weak self] in self?.acceptAll() }
        src.resume(); acceptSource = src
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 15, repeating: 15)
        t.setEventHandler { [weak self] in self?.housekeeping() }
        t.resume(); timer = t
        log("iniciou pid=\(getpid()) socket=\(socketPath)")
        return .started
    }

    func stop() { q.sync { teardownAll() } }

    /// Fecha tudo (precisa rodar na fila do daemon).
    private func teardownAll() {
        acceptSource?.cancel(); acceptSource = nil; timer?.cancel(); timer = nil
        for p in peers.values { p.close() }
        for s in sessions.values { teardown(s, killProcess: true) }
        sessions = [:]; peers = [:]
        if listenFD >= 0 { close(listenFD); listenFD = -1; unlink(socketPath) }
        if lockFD >= 0 { close(lockFD); lockFD = -1 }
    }

    /// Ponto de entrada de `Filchr ptyd`: roda até ficar ocioso.
    static func runForever() -> Never {
        // Sem signal(SIGPIPE, SIG_IGN): sinal ignorado é herdado pelos terminais (um `yes | head` veria erro de pipe em vez de morrer em silêncio).
        // Os sockets usam SO_NOSIGPIPE.
        let d = PtyDaemon(dataDir: HookCommand.dir)
        switch d.start() {
        case .started: dispatchMain()
        case .alreadyRunning: exit(0)
        case .failed(let why): FileHandle.standardError.write(Data("ptyd: \(why)\n".utf8)); exit(1)
        }
    }

    // MARK: conexões

    private func acceptAll() {
        while true {
            let c = accept(listenFD, nil, nil)
            if c < 0 { return }                                                  // EAGAIN: acabou a fila
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == geteuid() else { close(c); continue }          // só o mesmo usuário
            var one: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(c, F_SETFD, FD_CLOEXEC)
            _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)          // no macOS o socket aceito herda o modo não bloqueante do de escuta
            let peer = Peer(fd: c)
            peers[ObjectIdentifier(peer)] = peer
            Thread.detachNewThread { [weak self] in self?.readLoop(peer) }
        }
    }

    private func readLoop(_ p: Peer) {
        var decoder = PtyFrameCodec.Decoder()
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(p.fd, &buf, buf.count)
            if n <= 0 { if n < 0, errno == EINTR { continue }; break }
            guard let frames = decoder.feed(Data(buf[0..<n])) else { break }          // erro de protocolo
            if !frames.isEmpty { q.async { [weak self] in for f in frames { self?.handle(f, from: p) } } }
        }
        p.close()
        q.async { [weak self] in self?.peerGone(p) }
        p.writeQueue.async { close(p.fd) }           // depois de tudo o que já estava na fila de escrita
    }

    private func peerGone(_ p: Peer) {
        peers[ObjectIdentifier(p)] = nil
        if let s = p.session { s.attached.removeAll { $0 === p }; if s.attached.isEmpty { s.attachedBy = nil }; s.lastDetachAt = Date(); log("desanexou \(s.id)") }
        p.session = nil
    }

    // MARK: mensagens

    private func handle(_ f: PtyFrame, from p: Peer) {
        guard !p.isDead, let msg = f.msg else { return }
        if msg != .hello, !p.greeted { p.send(PtyFrame(.error, json: PtyProtocol.ErrorMsg(message: "faltou o hello"))); p.close(); return }
        switch msg {
        case .hello:
            guard let h = f.decode(PtyProtocol.Hello.self), h.v == PtyProtocol.version else {
                p.send(PtyFrame(.error, json: PtyProtocol.ErrorMsg(message: "versão do protocolo incompatível"))); p.close(); return
            }
            p.greeted = true
            p.send(PtyFrame(.ack, json: PtyProtocol.Ack(v: PtyProtocol.version, pid: getpid(), build: build)))
        case .list:
            p.send(PtyFrame(.listResult, json: PtyProtocol.ListResult(sessions: sessions.values.sorted { $0.startedAt < $1.startedAt }.map(info))))
        case .spawn:
            guard let r = f.decode(PtyProtocol.SpawnRequest.self) else { return reply(p, error("pedido de abrir inválido")) }
            spawn(r, for: p)
        case .attach:
            guard let r = f.decode(PtyProtocol.AttachRequest.self) else { return reply(p, error("pedido de anexar inválido")) }
            attach(r, for: p)
        case .input:
            guard let s = p.session, !s.exited else { return }
            writeAll(s.master, f.payload)
        case .resize:
            guard let s = p.session, !s.exited, let r = f.decode(PtyProtocol.ResizeRequest.self) else { return }
            resize(s, cols: r.cols, rows: r.rows)
        case .kill:
            guard let r = f.decode(PtyProtocol.KillRequest.self), let s = sessions[r.id] else { return reply(p, error("terminal não existe")) }
            kill(s, signal: r.signal, forget: r.forget)
            p.send(PtyFrame(.ok))
        case .status:
            guard let r = f.decode(PtyProtocol.StatusRequest.self), let s = sessions[r.id] else { return reply(p, error("terminal não existe")) }
            let fg = s.exited ? 0 : tcgetpgrp(s.master)
            p.send(PtyFrame(.statusResult, json: PtyProtocol.StatusResult(alive: !s.exited, pid: s.pid, fgPid: fg, busy: !s.exited && fg > 0 && fg != s.pid, exitCode: s.exitCode)))
        case .detach:
            p.close()
        case .shutdown:
            let force = f.decode(PtyProtocol.ShutdownRequest.self)?.force ?? false
            guard force || sessions.values.allSatisfy(\.exited) else { return reply(p, error("há terminais vivos")) }
            p.send(PtyFrame(.ok))
            log("encerramento pedido (force=\(force))")
            q.asyncAfter(deadline: .now() + 0.25) { [weak self] in guard let self else { return }; self.teardownAll(); self.onShutdown() }          // dá tempo de a resposta chegar
        default: break
        }
    }

    private func reply(_ p: Peer, _ f: PtyFrame) { p.send(f) }
    private func error(_ m: String) -> PtyFrame { PtyFrame(.error, json: PtyProtocol.ErrorMsg(message: m)) }

    private func info(_ s: Session) -> PtyProtocol.SessionInfo {
        .init(id: s.id, pid: s.pid, kind: s.kind, cwd: s.cwd, cols: s.cols, rows: s.rows, startedAt: s.startedAt.timeIntervalSince1970, attached: s.attached.count, exitCode: s.exitCode, attachedBy: s.attached.isEmpty ? nil : s.attachedBy)
    }

    // MARK: terminais

    private func spawn(_ r: PtyProtocol.SpawnRequest, for p: Peer) {
        guard r.exe.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: r.exe), !r.args.isEmpty else { return reply(p, error("programa inválido")) }
        let cols = min(max(r.cols, 2), 1000), rows = min(max(r.rows, 2), 1000)
        var ws = winsize(ws_row: UInt16(rows), ws_col: UInt16(cols), ws_xpixel: 0, ws_ypixel: 0)
        // O filho herda a máscara de sinais da thread que o cria. Uma thread do GCD pode ter sinais bloqueados, e um terminal que não recebe SIGWINCH nem SIGHUP
        // se comporta diferente de um terminal comum: libera todos só durante o fork.
        var none = sigset_t(), saved = sigset_t()
        sigemptyset(&none); pthread_sigmask(SIG_SETMASK, &none, &saved)
        defer { pthread_sigmask(SIG_SETMASK, &saved, nil) }
        guard let (pid, master) = PseudoTerminalHelpers.fork(andExec: r.exe, args: r.args, env: r.env, currentDirectory: r.cwd, desiredWindowSize: &ws) else {
            return reply(p, error("não consegui criar o terminal"))
        }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC); _ = fcntl(master, F_SETFL, O_NONBLOCK)     // os próximos filhos não herdam este terminal
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        let s = Session(id: id, kind: r.kind, cwd: r.cwd, cols: cols, rows: rows)
        s.pid = pid; s.master = master
        let rs = DispatchSource.makeReadSource(fileDescriptor: master, queue: q)
        rs.setEventHandler { [weak self, weak s] in if let self, let s { self.drain(s) } }
        rs.resume(); s.readSource = rs
        let ps = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: q)
        ps.setEventHandler { [weak self, weak s] in if let self, let s { self.processExited(s) } }
        ps.resume(); s.procSource = ps
        sessions[id] = s
        log("abriu \(id) pid=\(pid) tipo=\(r.kind) pasta=\((r.cwd as NSString).lastPathComponent)")
        p.send(PtyFrame(.spawned, json: PtyProtocol.Spawned(id: id, pid: pid)))
    }

    private func attach(_ r: PtyProtocol.AttachRequest, for p: Peer) {
        guard let s = sessions[r.id] else { return reply(p, error("terminal não existe")) }
        for old in s.attached where old !== p { old.close() }          // um app por vez: quem anexa depois assume
        s.attached = [p]; p.session = s; s.attachedBy = r.client
        if !s.exited, r.cols > 1, r.rows > 1, (r.cols != s.cols || r.rows != s.rows) { resize(s, cols: r.cols, rows: r.rows) }
        p.send(PtyFrame(.attached, json: PtyProtocol.Attached(id: s.id, pid: s.pid, cols: s.cols, rows: s.rows, exitCode: s.exitCode)))
        if r.replay {
            let snap = s.ring.snapshot
            var off = 0
            while off < snap.count { let end = min(off + PtyProtocol.chunkBytes, snap.count); p.send(PtyFrame(.data, snap[off..<end])); off = end }
        }
        if s.exited { p.send(PtyFrame(.exit, json: PtyProtocol.ExitMsg(code: s.exitCode))) }
        // O Claude é uma interface que se redesenha: depois do replay um SIGWINCH o faz desenhar a tela de agora (o replay sozinho pode ficar defasado se o anel perdeu o começo).
        else if r.replay, s.kind == "claude" { _ = Darwin.kill(-s.pid, SIGWINCH) }
        log("anexou \(s.id) replay=\(r.replay)")
    }

    private func resize(_ s: Session, cols: Int, rows: Int) {
        let c = min(max(cols, 2), 1000), r = min(max(rows, 2), 1000)
        var ws = winsize(ws_row: UInt16(r), ws_col: UInt16(c), ws_xpixel: 0, ws_ypixel: 0)
        _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: s.master, windowSize: &ws)
        s.cols = c; s.rows = r
    }

    private func kill(_ s: Session, signal sig: Int32, forget: Bool) {
        if s.exited { if forget { sessions[s.id] = nil; log("esqueceu \(s.id)") }; return }
        s.forgetOnExit = forget
        if sig > 0 { _ = Darwin.kill(-s.pid, sig); _ = Darwin.kill(s.pid, sig) }
        // Quem fecha o terminal quer que ele morra: um processo que ignora o SIGHUP leva o SIGKILL depois de 3 s.
        if forget, sig > 0, sig != SIGKILL {
            q.asyncAfter(deadline: .now() + 3) { [weak self, weak s] in
                guard let self, let s, !s.exited else { return }
                self.log("forçou \(s.id): ignorou o sinal \(sig)")
                _ = Darwin.kill(-s.pid, SIGKILL); _ = Darwin.kill(s.pid, SIGKILL)
            }
        }
    }

    /// Lê tudo o que o terminal escreveu: guarda no anel e repassa a quem está anexado.
    private func drain(_ s: Session) {
        guard s.master >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(s.master, &buf, buf.count)
            if n > 0 {
                let d = Data(buf[0..<n])
                s.ring.append(d)
                for peer in s.attached { var off = 0; while off < d.count { let e = min(off + PtyProtocol.chunkBytes, d.count); peer.send(PtyFrame(.data, d[off..<e])); off = e } }
            } else if n < 0, errno == EINTR { continue } else { return }
        }
    }

    private func processExited(_ s: Session) {
        guard !s.exited else { return }
        drain(s)
        var status: Int32 = 0
        waitpid(s.pid, &status, WNOHANG)
        let code: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        s.exitCode = code; s.exitedAt = Date()
        s.readSource?.cancel(); s.readSource = nil; s.procSource?.cancel(); s.procSource = nil
        if s.master >= 0 { close(s.master); s.master = -1 }
        for peer in s.attached { peer.send(PtyFrame(.exit, json: PtyProtocol.ExitMsg(code: code))) }
        log("saiu \(s.id) código=\(code)")
        if s.forgetOnExit { sessions[s.id] = nil }
    }

    private func teardown(_ s: Session, killProcess: Bool) {
        let wasAlive = !s.exited
        if wasAlive, killProcess { _ = Darwin.kill(-s.pid, SIGHUP); _ = Darwin.kill(s.pid, SIGHUP) }
        s.readSource?.cancel(); s.procSource?.cancel()
        if s.master >= 0 { close(s.master); s.master = -1 }
        guard wasAlive, killProcess else { return }
        // Recolhe o processo (sem isso ele fica zumbi enquanto o ptyd viver): dá 300 ms ao SIGHUP e depois manda o SIGKILL.
        var status: Int32 = 0
        for _ in 0..<30 { if waitpid(s.pid, &status, WNOHANG) != 0 { return }; usleep(10_000) }
        _ = Darwin.kill(-s.pid, SIGKILL); _ = Darwin.kill(s.pid, SIGKILL)
        waitpid(s.pid, &status, 0)
    }

    /// Escreve a entrada do usuário no terminal (o PTY pode estar cheio por um instante).
    private func writeAll(_ fd: Int32, _ data: Data) {
        guard fd >= 0 else { return }
        var off = 0, tries = 0
        data.withUnsafeBytes { raw in
            while off < data.count, tries < 400 {
                let n = write(fd, raw.baseAddress! + off, data.count - off)
                if n > 0 { off += n; tries = 0 } else if n < 0, errno == EAGAIN || errno == EINTR { tries += 1; usleep(2_000) } else { break }
            }
        }
    }

    // MARK: limpeza

    /// Para os testes: roda a limpeza agora, sem esperar o relógio.
    func forceHousekeepingForTests() { q.async { [weak self] in self?.housekeeping() } }

    private func housekeeping() {
        let now = Date()
        for s in Array(sessions.values) {
            if s.exited, s.attached.isEmpty, let at = s.exitedAt, now.timeIntervalSince(at) > Self.exitedKeepSeconds { sessions[s.id] = nil }
            else if !s.exited, s.attached.isEmpty, now.timeIntervalSince(s.lastDetachAt) > Self.orphanSeconds { log("encerrou \(s.id): sem app há 24 h"); kill(s, signal: SIGHUP, forget: true) }
        }
        if !sessions.isEmpty || !peers.isEmpty { idleSince = now }
        else if now.timeIntervalSince(idleSince) > idleLimit { log("ocioso: encerrando"); teardownAll(); onShutdown() }
    }

    private func log(_ text: String) {
        let line = ISO8601DateFormatter().string(from: Date()) + " " + text + "\n"
        let fd = open(PtyPaths.logPath(dataDir: dataDir), O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        _ = line.withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }
}

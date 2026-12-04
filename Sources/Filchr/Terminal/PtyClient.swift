import Foundation
import Darwin

/// Uma conexão com o ptyd (socket Unix). Bloqueante, com tempo limite: o app só a usa em perguntas curtas ou numa thread própria de leitura.
final class PtyConnection {
    let fd: Int32
    private var closed = false
    private let lock = NSLock()
    init(fd: Int32) { self.fd = fd }

    static func connect(path: String, timeout: TimeInterval = 1) -> PtyConnection? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { Darwin.close(fd); return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { p in p.withMemoryRebound(to: CChar.self, capacity: 104) { _ = strlcpy($0, path, 104) } }
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else { Darwin.close(fd); return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - Double(Int(timeout))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return PtyConnection(fd: fd)
    }

    func setReadTimeout(_ t: TimeInterval?) {
        var tv = timeval(tv_sec: Int(t ?? 0), tv_usec: Int32(((t ?? 0) - Double(Int(t ?? 0))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    @discardableResult func send(_ f: PtyFrame) -> Bool {
        let data = PtyFrameCodec.encode(f)
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return false }
        var off = 0
        return data.withUnsafeBytes { raw in
            while off < data.count {
                let n = write(fd, raw.baseAddress! + off, data.count - off)
                if n > 0 { off += n } else if n < 0, errno == EINTR { continue } else { return false }
            }
            return true
        }
    }

    private var decoder = PtyFrameCodec.Decoder()
    private var queued: [PtyFrame] = []

    /// A próxima mensagem inteira (nil: o outro lado fechou, deu tempo esgotado ou houve erro).
    func readFrame() -> PtyFrame? {
        if !queued.isEmpty { return queued.removeFirst() }
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &buf, buf.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            guard let frames = decoder.feed(Data(buf[0..<n])) else { return nil }
            queued += frames
            if !queued.isEmpty { return queued.removeFirst() }
        }
    }

    /// Desliga a conexão (quem estiver lendo recebe o fim). O descritor só é fechado no `deinit`, quando ninguém mais o usa: fechá-lo aqui, com outra thread ainda
    /// dentro de `read`, deixava o número livre para ser reaproveitado e essa thread lia de um descritor alheio.
    func close() {
        lock.lock(); let was = closed; closed = true; lock.unlock()
        if !was { shutdown(fd, SHUT_RDWR) }
    }
    deinit { close(); Darwin.close(fd) }
}

/// O fluxo de um terminal anexado: bytes que chegam (anel e depois ao vivo), a saída do processo e o fim da conexão, sempre na fila principal.
final class PtyStream {
    let id: String
    let pid: pid_t
    private let conn: PtyConnection
    private var stopped = false
    var onData: ((Data) -> Void)?
    var onExit: ((Int32?) -> Void)?
    var onClose: (() -> Void)?

    fileprivate init(id: String, pid: pid_t, conn: PtyConnection) { self.id = id; self.pid = pid; self.conn = conn }

    /// Começa a ler. Chamar depois de ligar os callbacks.
    func start() {
        conn.setReadTimeout(nil)
        Thread.detachNewThread { [self] in
            var sawExit = false
            while let f = conn.readFrame() {
                switch f.msg {
                case .data: let d = f.payload; DispatchQueue.main.async { self.onData?(d) }
                case .exit: sawExit = true; let code = f.decode(PtyProtocol.ExitMsg.self)?.code; DispatchQueue.main.async { self.onExit?(code) }
                default: break
                }
            }
            DispatchQueue.main.async { if !sawExit { self.onClose?() } }
        }
    }

    func input(_ bytes: ArraySlice<UInt8>) { conn.send(PtyFrame(.input, Data(bytes))) }
    func resize(cols: Int, rows: Int) { conn.send(PtyFrame(.resize, json: PtyProtocol.ResizeRequest(cols: cols, rows: rows))) }
    func close() { conn.close() }
}

/// O lado do app: acha (ou liga) o ptyd e faz as perguntas. `launch` é trocável para os testes subirem um daemon dentro do processo.
struct PtyClient {
    var dataDir: URL = HookCommand.dir
    var launch: ((URL) -> Bool) = PtyClient.launchDetached
    var socketPath: String { PtyPaths.socketPath(dataDir: dataDir) }

    /// Conecta e cumprimenta. nil: não há daemon (ou é de outra versão do protocolo, que nem tem o mesmo socket).
    func connect(timeout: TimeInterval = 1) -> PtyConnection? {
        guard let c = PtyConnection.connect(path: socketPath, timeout: timeout) else { return nil }
        c.setReadTimeout(timeout)
        c.send(PtyFrame(.hello, json: PtyProtocol.Hello(v: PtyProtocol.version)))
        guard let ack = c.readFrame(), ack.msg == .ack else { c.close(); return nil }
        return c
    }

    /// O que o ptyd diz de si no hello (pid e build). nil: não há daemon.
    func ack() -> PtyProtocol.Ack? {
        guard let c = PtyConnection.connect(path: socketPath, timeout: 1) else { return nil }
        defer { c.close() }
        c.setReadTimeout(1)
        c.send(PtyFrame(.hello, json: PtyProtocol.Hello(v: PtyProtocol.version)))
        guard let f = c.readFrame(), f.msg == .ack else { return nil }
        return f.decode(PtyProtocol.Ack.self)
    }

    /// Pede ao ptyd que se encerre. Sem `force` ele só sai vazio; com `force` mata os terminais. true = ele aceitou.
    @discardableResult
    func shutdown(force: Bool) -> Bool {
        ask(PtyFrame(.shutdown, json: PtyProtocol.ShutdownRequest(force: force)))?.msg == .ok
    }

    /// Garante um daemon no ar: tenta conectar; se não há, o liga solto do app e espera até `timeout`.
    func ensureRunning(timeout: TimeInterval = 3) -> Bool {
        if let c = connect() { c.close(); return true }
        guard launch(dataDir) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let c = connect() { c.close(); return true }
            usleep(50_000)
        }
        return false
    }

    private func ask(_ f: PtyFrame, timeout: TimeInterval = 1) -> PtyFrame? {
        guard let c = connect(timeout: timeout) else { return nil }
        defer { c.close() }
        guard c.send(f) else { return nil }
        return c.readFrame()
    }

    func list() -> [PtyProtocol.SessionInfo]? {
        guard let r = ask(PtyFrame(.list)), r.msg == .listResult else { return nil }
        return r.decode(PtyProtocol.ListResult.self)?.sessions
    }

    func spawn(_ req: PtyProtocol.SpawnRequest) -> PtyProtocol.Spawned? {
        guard let r = ask(PtyFrame(.spawn, json: req), timeout: 3), r.msg == .spawned else { return nil }
        return r.decode(PtyProtocol.Spawned.self)
    }

    func status(id: String) -> PtyProtocol.StatusResult? {
        guard let r = ask(PtyFrame(.status, json: PtyProtocol.StatusRequest(id: id)), timeout: 0.3), r.msg == .statusResult else { return nil }
        return r.decode(PtyProtocol.StatusResult.self)
    }

    @discardableResult
    func kill(id: String, signal: Int32 = SIGHUP, forget: Bool) -> Bool {
        ask(PtyFrame(.kill, json: PtyProtocol.KillRequest(id: id, signal: signal, forget: forget)))?.msg == .ok
    }

    /// Anexa a um terminal. O primeiro retorno traz o estado; os bytes e a saída chegam pelos callbacks de `PtyStream` depois de `start()`.
    func attach(id: String, replay: Bool, cols: Int, rows: Int, client: String = "app") -> (stream: PtyStream, info: PtyProtocol.Attached)? {
        guard let c = connect() else { return nil }
        guard c.send(PtyFrame(.attach, json: PtyProtocol.AttachRequest(id: id, replay: replay, cols: cols, rows: rows, client: client))),
              let f = c.readFrame(), f.msg == .attached, let info = f.decode(PtyProtocol.Attached.self) else { c.close(); return nil }
        return (PtyStream(id: info.id, pid: info.pid, conn: c), info)
    }

    /// Liga `Filchr ptyd` solto do app (sessão própria, sem terminal): ele sobrevive a fechar o app.
    static func launchDetached(dataDir: URL) -> Bool { launchDetached(dataDir: dataDir, executable: Bundle.main.executablePath ?? StableBinary.resolvedTarget()) }

    static func launchDetached(dataDir: URL, executable: String?) -> Bool {
        guard let exe = executable else { return false }
        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr); defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions); defer { posix_spawn_file_actions_destroy(&actions) }
        for fd in 0...2 { posix_spawn_file_actions_addopen(&actions, Int32(fd), "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
        var env = ProcessInfo.processInfo.environment
        env["FILCHR_DATA_DIR"] = dataDir.path
        let cEnv = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let cArgs = [strdup(exe), strdup("ptyd"), nil]
        defer { cEnv.forEach { free($0) }; cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        return posix_spawn(&pid, exe, &actions, &attr, cArgs, cEnv) == 0
    }
}

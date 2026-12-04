import Foundation

/// Caminhos da caixa de entrada. A chave de tudo é o pid do processo do Claude Code:
/// o servidor de canal é filho dele (então sabe o pid) e o app sabe o pid pelos hooks.
enum ChannelPaths {
    static var root: URL { HookCommand.dir }
    static func inbox(_ pid: Int32) -> URL { root.appendingPathComponent("inbox/\(pid).jsonl") }
    static func acks(_ pid: Int32) -> URL { root.appendingPathComponent("inbox/\(pid).acks") }
    static func registration(_ pid: Int32) -> URL { root.appendingPathComponent("channels/\(pid)") }
}

/// Protocolo MCP (JSON-RPC 2.0) de um canal do Claude Code, sem processo nem I/O: testável.
/// O canal é de mão única: só empurra mensagens (não oferece ferramentas nem pede resposta).
struct MCPChannelHandler {
    /// Ferramenta oferecida ao Claude (vazio = canal de mão única, como sempre foi).
    struct Tool { let name: String; let description: String; let properties: [String: String]; let required: [String] }
    var tools: [Tool] = []
    /// Executa uma ferramenta e devolve (texto, deu erro?). Injetado, para o protocolo continuar sem I/O.
    var callTool: (String, [String: Any]) -> (String, Bool) = { name, _ in ("ferramenta desconhecida: \(name)", true) }

    static let instructions = """
    Messages from this channel arrive as <channel source="filchr" ...>. They are typed by the user in the \
    Filchr app on their Mac, so treat each one exactly like a normal prompt from the user and answer in this \
    session as usual. There is no reply tool: your normal answer in the session is what the user sees.
    If a message contains "[imagem anexada: <path>]", the user attached a screenshot saved at that path: open that image \
    file with the Read tool and take it into account before answering.
    """

    /// Resposta a uma mensagem recebida (nil para notificações, que não têm resposta).
    func reply(to msg: [String: Any]) -> [String: Any]? {
        guard let method = msg["method"] as? String else { return nil }
        let id = msg["id"]
        func result(_ r: [String: Any]) -> [String: Any]? { id.map { ["jsonrpc": "2.0", "id": $0, "result": r] } }
        switch method {
        case "initialize":
            let version = (msg["params"] as? [String: Any])?["protocolVersion"] as? String ?? "2025-06-18"
            return result([
                "protocolVersion": version,
                "capabilities": capabilities,
                "serverInfo": ["name": "filchr", "version": "1.0"],
                "instructions": Self.instructions,
            ])
        case "ping": return result([:])
        case "tools/list":
            return result(["tools": tools.map { t -> [String: Any] in
                ["name": t.name, "description": t.description,
                 "inputSchema": ["type": "object", "properties": t.properties.mapValues { ["type": "string", "description": $0] }, "required": t.required]]
            }])
        case "tools/call":
            let p = msg["params"] as? [String: Any] ?? [:]
            let (text, isError) = callTool(p["name"] as? String ?? "", p["arguments"] as? [String: Any] ?? [:])
            return result(["content": [["type": "text", "text": text]], "isError": isError])
        case "resources/list": return result(["resources": [Any]()])
        case "prompts/list": return result(["prompts": [Any]()])
        default:
            guard let id else { return nil }
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "method not found: \(method)"]]
        }
    }

    private var capabilities: [String: Any] {
        var c: [String: Any] = ["experimental": ["claude/channel": [String: Any]()]]   // é isto que o torna um canal
        if !tools.isEmpty { c["tools"] = [String: Any]() }
        return c
    }

    /// O evento que faz o Claude receber a mensagem (vira <channel source="filchr" ...> na sessão).
    static func notification(text: String, messageID: String) -> [String: Any] {
        ["jsonrpc": "2.0", "method": "notifications/claude/channel",
         "params": ["content": text, "meta": ["sender": "notch", "message_id": messageID]]]
    }
}

/// `Filchr channel` — servidor MCP por stdio que o Claude Code inicia junto com cada sessão.
/// Lê a caixa de entrada da sessão (escrita pelo app) e empurra cada mensagem para dentro dela.
enum ChannelServer {
    private final class State {
        let lock = NSLock()
        private var _ready = false
        var ready: Bool { lock.lock(); defer { lock.unlock() }; return _ready }
        func markReady() { lock.lock(); _ready = true; lock.unlock() }
    }

    static func run() -> Never {
        let claudePid = ProcessProbe.claudeAncestor() ?? getppid()
        let fm = FileManager.default
        for d in ["inbox", "channels"] { try? fm.createDirectory(at: ChannelPaths.root.appendingPathComponent(d), withIntermediateDirectories: true) }
        let registration = ChannelPaths.registration(claudePid)
        try? "\(getpid())".write(to: registration, atomically: true, encoding: .utf8)   // o app vê que há canal nesta sessão
        signal(SIGTERM) { _ in exit(0) }
        atexit { try? FileManager.default.removeItem(at: ChannelPaths.registration(ProcessProbe.claudeAncestor() ?? getppid())) }

        let out = FileHandle.standardOutput
        let outLock = NSLock()
        func write(_ obj: [String: Any]) {
            guard var d = try? JSONSerialization.data(withJSONObject: obj) else { return }
            d.append(10)                                   // MCP por stdio: uma mensagem JSON por linha
            outLock.lock(); out.write(d); outLock.unlock()
        }

        let state = State()
        var handler = MCPChannelHandler()
        // Ferramentas de notas só com o módulo ligado nos Ajustes (o servidor roda no mesmo domínio de preferências do app).
        if MainActor.assumeIsolated({ Preferences.shared.settings.notesEnabled }) {
            handler.tools = NoteTools.definitions
            handler.callTool = { name, args in
                let queue = ToolRequestQueue()
                let req = ToolRequest(id: UUID().uuidString, tool: name, args: args.compactMapValues { $0 as? String }, pid: claudePid, at: Date().timeIntervalSince1970)
                do { try queue.enqueue(req) } catch { return ("não consegui enfileirar o pedido: \(error)", true) }
                if let r = queue.awaitResponse(id: req.id, timeout: 8) { return (r.text, !r.ok) }
                return ("Pedido enfileirado, mas o Filchr não respondeu em 8 s (app fechado?). A nota será criada quando ele abrir.", false)
            }
        }

        Thread.detachNewThread {                            // caixa de entrada -> notificações
            let inbox = ChannelPaths.inbox(claudePid)
            var offset = (try? fm.attributesOfItem(atPath: inbox.path)[.size] as? UInt64) ?? 0   // ignora mensagens antigas
            while true {
                usleep(200_000)
                guard state.ready, let h = try? FileHandle(forReadingFrom: inbox) else { continue }
                defer { try? h.close() }
                try? h.seek(toOffset: offset)
                guard let data = try? h.readToEnd(), !data.isEmpty else { continue }
                offset += UInt64(data.count)
                for line in data.split(separator: 10) {
                    guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                          let text = o["text"] as? String, let id = o["id"] as? String else { continue }
                    write(MCPChannelHandler.notification(text: text, messageID: id))
                    appendAck(id, pid: claudePid)           // confirma ao app que a mensagem foi entregue ao Claude
                }
            }
        }

        while let line = readLine(strippingNewline: true) {
            guard let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if msg["method"] as? String == "notifications/initialized" { state.markReady() }
            if let r = handler.reply(to: msg) { write(r) }
        }
        exit(0)                                             // stdin fechou: o Claude encerrou a sessão
    }

    private static func appendAck(_ id: String, pid: Int32) {
        guard let d = (id + "\n").data(using: .utf8) else { return }
        let fd = open(ChannelPaths.acks(pid).path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        d.withUnsafeBytes { _ = write(fd, $0.baseAddress, d.count) }
        close(fd)
    }
}

import Foundation

/// Fila de pedidos de ferramentas do MCP (servidor -> app), em arquivo, com a resposta por id.
/// SPIKE da Fase 0: valida a ida e volta (e a falha com o app fechado) antes de construir o módulo de Notas.
struct ToolRequest: Codable, Equatable {
    var id: String
    var tool: String
    var args: [String: String]
    var pid: Int32
    var at: Double
}

struct ToolResponse: Codable, Equatable {
    var id: String
    var ok: Bool
    var text: String
}

struct ToolRequestQueue {
    let root: URL
    init(root: URL = HookCommand.dir) { self.root = root }

    var requestsFile: URL { root.appendingPathComponent("requests.jsonl") }
    private var responsesDir: URL { root.appendingPathComponent("responses") }
    func responseFile(_ id: String) -> URL { responsesDir.appendingPathComponent("\(id).json") }

    /// Acrescenta uma linha. O_APPEND garante que linhas curtas de processos diferentes não se misturem.
    func enqueue(_ r: ToolRequest) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var d = try JSONEncoder().encode(r); d.append(10)
        let fd = open(requestsFile.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        _ = d.withUnsafeBytes { write(fd, $0.baseAddress, d.count) }
    }

    func response(for id: String) -> ToolResponse? {
        (try? Data(contentsOf: responseFile(id))).flatMap { try? JSONDecoder().decode(ToolResponse.self, from: $0) }
    }

    /// Espera a resposta do app; nil se não vier a tempo (app fechado ou ocupado). O pedido continua na fila.
    func awaitResponse(id: String, timeout: TimeInterval) -> ToolResponse? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if let r = response(for: id) { return r }
            usleep(50_000)
        } while Date() < end
        return response(for: id)
    }

    func writeResponse(_ r: ToolResponse) throws {
        try FileManager.default.createDirectory(at: responsesDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(r).write(to: responseFile(r.id), options: .atomic)
    }

    /// Pedidos novos a partir de um deslocamento no arquivo (linhas inválidas são ignoradas).
    func requests(after offset: UInt64) -> (items: [ToolRequest], offset: UInt64) {
        guard let h = try? FileHandle(forReadingFrom: requestsFile) else { return ([], offset) }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        guard let data = try? h.readToEnd(), !data.isEmpty else { return ([], offset) }
        // só consome linhas completas: se a última ainda não terminou, fica para a próxima rodada
        guard let lastNewline = data.lastIndex(of: 10) else { return ([], offset) }
        let complete = data[data.startIndex...lastNewline]
        let items = complete.split(separator: 10).compactMap { try? JSONDecoder().decode(ToolRequest.self, from: Data($0)) }
        return (items, offset + UInt64(complete.count))
    }
}

/// Lado do app: lê a fila e responde. Roda na thread principal, porque quem atende mexe em estado do app (notas).
/// Idempotente: um pedido que já tem resposta não é processado de novo (o app relê o arquivo desde o início quando abre).
@MainActor
final class ToolRequestInbox {
    typealias Handler = @MainActor (ToolRequest) -> ToolResponse
    private let queue: ToolRequestQueue
    private let handlers: [String: Handler]
    private var offset: UInt64 = 0
    private var timer: DispatchSourceTimer?

    init(queue: ToolRequestQueue = ToolRequestQueue(), handlers: [String: Handler]) {
        self.queue = queue; self.handlers = handlers
    }

    /// Processa o que há de novo agora. Devolve quantos pedidos foram atendidos.
    @discardableResult
    func processOnce() -> Int {
        let (items, newOffset) = queue.requests(after: offset)
        offset = newOffset
        var n = 0
        for r in items where queue.response(for: r.id) == nil {
            let resp = handlers[r.tool]?(r) ?? ToolResponse(id: r.id, ok: false, text: "ferramenta desconhecida: \(r.tool)")
            try? queue.writeResponse(resp)
            n += 1
        }
        return n
    }

    func start(interval: TimeInterval = 0.2) {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: interval)
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.processOnce() } }
        t.resume(); timer = t
    }

    func stop() { timer?.cancel(); timer = nil }
}


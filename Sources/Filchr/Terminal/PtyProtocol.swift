import Foundation

/// A conversa entre o app e o `Filchr ptyd` (o processo que é dono dos terminais). Mensagens com tamanho e tipo:
/// `[u32 tamanho, big-endian][u8 tipo][carga]`, onde o tamanho conta o tipo mais a carga. Controle em JSON; bytes de terminal crus.
/// Uma conexão serve a um terminal (modo "anexar") ou a uma ou mais perguntas curtas (listar, abrir, encerrar, estado).
enum PtyProtocol {
    /// Faz parte do nome do socket (`ptyd-<versão>.sock`): versões incompatíveis nunca se falam, cada uma tem o seu daemon.
    static let version = 1
    static let maxPayload = 4 * 1024 * 1024
    static let ringBytes = 2 * 1024 * 1024
    static let chunkBytes = 32 * 1024

    enum Msg: UInt8 {
        // do app para o ptyd
        case hello = 0x01, list = 0x02, spawn = 0x03, attach = 0x04, input = 0x05, resize = 0x06, kill = 0x07, status = 0x08, detach = 0x09, shutdown = 0x0A
        // do ptyd para o app
        case ack = 0x81, listResult = 0x82, spawned = 0x83, data = 0x84, exit = 0x85, statusResult = 0x86, attached = 0x87, ok = 0x88, error = 0x8F
    }

    struct Hello: Codable, Equatable { var v: Int }
    struct Ack: Codable, Equatable { var v: Int; var pid: Int32; var build: String? = nil }
    /// `force`: encerra também com terminais vivos (os mata). Sem `force`, o ptyd só sai se estiver vazio.
    struct ShutdownRequest: Codable, Equatable { var force: Bool }
    struct SpawnRequest: Codable, Equatable {
        var kind: String; var cwd: String; var exe: String; var args: [String]; var env: [String]; var cols: Int; var rows: Int
    }
    struct Spawned: Codable, Equatable { var id: String; var pid: Int32 }
    /// `client`: quem está anexando, "app" (o Filchr) ou "cli" (`Filchr claude` ou `Filchr attach` num terminal de fora). O app usa isto para listar o que é de outro terminal.
    struct AttachRequest: Codable, Equatable { var id: String; var replay: Bool; var cols: Int; var rows: Int; var client: String? = nil }
    struct Attached: Codable, Equatable { var id: String; var pid: Int32; var cols: Int; var rows: Int; var exitCode: Int32? }
    struct ResizeRequest: Codable, Equatable { var cols: Int; var rows: Int }
    struct KillRequest: Codable, Equatable { var id: String; var signal: Int32; var forget: Bool }
    struct StatusRequest: Codable, Equatable { var id: String }
    struct StatusResult: Codable, Equatable { var alive: Bool; var pid: Int32; var fgPid: Int32; var busy: Bool; var exitCode: Int32? }
    struct ExitMsg: Codable, Equatable { var code: Int32? }
    struct SessionInfo: Codable, Equatable {
        var id: String; var pid: Int32; var kind: String; var cwd: String; var cols: Int; var rows: Int
        var startedAt: Double; var attached: Int; var exitCode: Int32?
        var attachedBy: String? = nil          // "app", "cli" ou nil (ninguém anexado)
    }
    struct ListResult: Codable, Equatable { var sessions: [SessionInfo] }
    struct ErrorMsg: Codable, Equatable { var message: String }
}

struct PtyFrame: Equatable {
    var type: UInt8
    var payload: Data
    init(_ msg: PtyProtocol.Msg, _ payload: Data = Data()) { type = msg.rawValue; self.payload = payload }
    init(type: UInt8, payload: Data) { self.type = type; self.payload = payload }
    var msg: PtyProtocol.Msg? { PtyProtocol.Msg(rawValue: type) }

    init<T: Encodable>(_ msg: PtyProtocol.Msg, json: T) { self.init(msg, (try? JSONEncoder().encode(json)) ?? Data()) }
    func decode<T: Decodable>(_ t: T.Type) -> T? { try? JSONDecoder().decode(T.self, from: payload) }
}

enum PtyFrameCodec {
    static func encode(_ f: PtyFrame) -> Data {
        var d = Data(capacity: 5 + f.payload.count)
        var len = UInt32(f.payload.count + 1).bigEndian
        withUnsafeBytes(of: &len) { d.append(contentsOf: $0) }
        d.append(f.type)
        d.append(f.payload)
        return d
    }

    /// Junta o que chega do socket (em pedaços de qualquer tamanho) e devolve as mensagens completas.
    struct Decoder {
        private var buffer = Data()
        private(set) var failed = false

        /// nil = erro de protocolo (tamanho zero ou acima do limite): quem chama fecha a conexão.
        mutating func feed(_ data: Data) -> [PtyFrame]? {
            guard !failed else { return nil }
            buffer.append(data)
            var out: [PtyFrame] = []
            while buffer.count >= 5 {
                let base = buffer.startIndex
                let len = buffer[base..<base + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                guard len >= 1, Int(len) - 1 <= PtyProtocol.maxPayload else { failed = true; return nil }
                guard buffer.count >= 4 + Int(len) else { break }
                out.append(PtyFrame(type: buffer[base + 4], payload: Data(buffer[(base + 5)..<(base + 4 + Int(len))])))
                buffer = Data(buffer[(base + 4 + Int(len))...])
            }
            return out
        }
    }
}

/// O que um terminal já escreveu, limitado em bytes: o mais antigo sai primeiro. Serve para reanexar e mostrar a tela de novo.
struct PtyRing {
    let capacity: Int
    private var chunks: [Data] = []
    private(set) var count = 0
    init(capacity: Int = PtyProtocol.ringBytes) { self.capacity = capacity }

    mutating func append(_ d: Data) {
        guard !d.isEmpty else { return }
        chunks.append(d); count += d.count
        while count > capacity, let first = chunks.first {
            let excess = count - capacity
            if first.count <= excess { chunks.removeFirst(); count -= first.count }
            else { chunks[0] = Data(first.dropFirst(excess)); count -= excess }
        }
    }

    var snapshot: Data { chunks.reduce(into: Data(capacity: count)) { $0.append($1) } }
}

/// Identifica o código que está rodando: tamanho e data do executável. O app e o ptyd são o mesmo binário, então "build diferente" quer dizer que o
/// ptyd foi iniciado por uma versão anterior do app (a compatibilidade do protocolo é por versão, não por código).
enum PtyBuild {
    static let current: String = identify(path: Bundle.main.executablePath ?? CommandLine.arguments[0])

    static func identify(path: String) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (a?[.size] as? Int) ?? 0, mtime = Int((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        return "\(size)-\(mtime)"
    }
}

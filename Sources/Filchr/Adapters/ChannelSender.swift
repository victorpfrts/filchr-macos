import Foundation

/// Envia mensagens para uma sessão do Claude Code pelo canal MCP do Filchr, em qualquer terminal:
/// grava na caixa de entrada da sessão; o servidor de canal (dentro do Claude) a empurra para a conversa.
enum ChannelSender {
    static let maxLength = 8000

    /// A sessão tem canal quando o servidor de canal se registrou para o pid dela e o Claude ainda está vivo.
    static func isAvailable(_ s: AgentSession) -> Bool {
        s.pid > 0 && FileManager.default.fileExists(atPath: ChannelPaths.registration(s.pid).path) && ProcessProbe.isClaudeAlive(s.pid)
    }

    /// Diferente do envio por teclas, aqui as quebras de linha são seguras (é uma mensagem, não teclado).
    static func clean(_ raw: String) -> String? {
        let scalars = raw.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || ($0.value >= 32 && $0.value != 127) }
        let t = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(maxLength))
    }

    static func send(_ raw: String, to s: AgentSession, ackTimeout: Double = 4) async -> Result<Void, TerminalSender.Failure> {
        guard isAvailable(s) else { return .failure(.unavailable) }
        guard let text = clean(raw) else { return .failure(.empty) }
        let id = UUID().uuidString
        guard append(text, id: id, pid: s.pid) else { return .failure(.rejected) }
        let deadline = Date().addingTimeInterval(ackTimeout)
        while Date() < deadline {                           // espera o servidor de canal confirmar a entrega
            if acked(id, pid: s.pid) { return .success(()) }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return .failure(.unconfirmed)
    }

    /// Escreve uma linha na caixa de entrada (uma única write: a linha é atômica).
    @discardableResult
    static func append(_ text: String, id: String, pid: Int32) -> Bool {
        try? FileManager.default.createDirectory(at: ChannelPaths.root.appendingPathComponent("inbox"), withIntermediateDirectories: true)
        let o: [String: Any] = ["id": id, "text": text, "ts": Date().timeIntervalSince1970]
        guard var d = try? JSONSerialization.data(withJSONObject: o) else { return false }
        d.append(10)
        let fd = open(ChannelPaths.inbox(pid).path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return d.withUnsafeBytes { write(fd, $0.baseAddress, d.count) } == d.count
    }

    static func acked(_ id: String, pid: Int32) -> Bool {
        ((try? String(contentsOf: ChannelPaths.acks(pid), encoding: .utf8)) ?? "").split(separator: "\n").contains { $0 == id }
    }
}

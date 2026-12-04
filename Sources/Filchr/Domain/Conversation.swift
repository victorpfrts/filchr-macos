import Foundation

/// Uma linha da conversa, já pronta para desenhar como num terminal.
struct ConvLine: Identifiable, Equatable {
    enum Kind { case user, assistant, tool, result }
    let id: String
    var kind: Kind
    var text: String
    var name = ""      // só para .tool
    var queued = false        // sua mensagem já chegou ao Claude, mas ele ainda não a processou (está ocupado)
    var messageID: String?    // id da mensagem enviada pelo canal (liga "na fila" à mensagem processada)
}

/// Traduz o transcript do Claude Code (JSONL, formato não documentado) em linhas de conversa.
/// Tolerante por desenho: qualquer campo desconhecido é ignorado, nunca quebra.
enum TranscriptParser {
    /// A área da conversa rola, então o texto vai inteiro; o limite só protege contra mensagens gigantes.
    static let maxAssistantText = 30_000
    static let maxUserText = 6_000

    static func parse(_ record: [String: Any], fallbackID: String) -> [ConvLine] {
        // Mensagem que entrou na fila do Claude: o arquivo registra na hora, mas só grava a mensagem do usuário quando
        // ele a processa (com o Claude ocupado, isso pode levar bastante). Mostrar já como "na fila" tira a dúvida.
        if record["type"] as? String == "queue-operation", record["operation"] as? String == "enqueue",
           let content = record["content"] as? String {
            let t = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if let ch = channelMessage(t) {
                return [ConvLine(id: "q#\(ch.id ?? String(t.hashValue))", kind: .user, text: clip(ch.text, maxUserText), queued: true, messageID: ch.id)]
            }
            guard !t.isEmpty, !t.hasPrefix("<") else { return [] }
            return [ConvLine(id: "q#\(record["timestamp"] as? String ?? "")#\(t.hashValue)", kind: .user, text: clip(t, maxUserText), queued: true)]
        }
        // Registros "meta" são bastidor, exceto a mensagem que veio de um canal (é isso que você digitou no notch).
        let fromChannel = (record["origin"] as? [String: Any])?["kind"] as? String == "channel"
        guard record["isMeta"] as? Bool != true || fromChannel, record["isSidechain"] as? Bool != true,
              let type = record["type"] as? String, type == "user" || type == "assistant",
              let msg = record["message"] as? [String: Any] else { return [] }
        let base = record["uuid"] as? String ?? fallbackID
        var out: [ConvLine] = []

        func add(_ kind: ConvLine.Kind, _ text: String, name: String = "") {
            out.append(ConvLine(id: "\(base)#\(out.count)", kind: kind, text: text, name: name))
        }

        if let s = msg["content"] as? String {
            if type == "user", let t = userText(s) { add(.user, t); out[out.count - 1].messageID = channelMessage(s.trimmingCharacters(in: .whitespacesAndNewlines))?.id }
            return out
        }
        for block in msg["content"] as? [[String: Any]] ?? [] {
            switch (type, block["type"] as? String) {
            case ("user", "text"):
                if let t = userText(block["text"] as? String ?? "") { add(.user, t); out[out.count - 1].messageID = channelMessage((block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))?.id }
            case ("user", "tool_result"):
                let failed = block["is_error"] as? Bool == true
                if let t = resultText(block["content"]) { add(.result, (failed ? "✗ " : "") + t) }
            case ("assistant", "text"):
                let t = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { add(.assistant, clip(t, maxAssistantText)) }
            case ("assistant", "tool_use"):
                let (name, arg) = HookCommand.describe(tool: block["name"] as? String ?? "?", input: block["input"] as? [String: Any] ?? [:])
                add(.tool, arg, name: name)
            default: break     // thinking, imagens etc.
            }
        }
        return out
    }

    /// Texto que você digitou. Blocos injetados pelo sistema (<system-reminder>, comandos) ficam de fora.
    private static func userText(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Mensagem enviada pelo notch: chega ao Claude como <channel source="filchr" ...>texto</channel>.
        if let ch = channelMessage(t) { return ch.text.isEmpty ? nil : clip(ch.text, maxUserText) }
        if t.isEmpty || t.hasPrefix("<") { return nil }
        return clip(t, maxUserText)
    }

    private static func resultText(_ content: Any?) -> String? {
        var s = ""
        if let c = content as? String { s = c }
        else if let blocks = content as? [[String: Any]] { s = blocks.compactMap { $0["text"] as? String }.joined(separator: " ") }
        let first = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return first.isEmpty ? nil : clip(first.trimmingCharacters(in: .whitespaces), 160)
    }

    /// (texto, message_id) de uma mensagem enviada pelo Filchr, ou nil se não for uma.
    static func channelMessage(_ t: String) -> (text: String, id: String?)? {
        guard let m = t.range(of: #"(?s)^<channel[^>]*source="(?:filchr|agentnotch)"[^>]*>(.*)</channel>$"#, options: .regularExpression) else { return nil }
        let whole = String(t[m])
        let open = whole.range(of: #"^<channel[^>]*>"#, options: .regularExpression).map { String(whole[$0]) } ?? ""
        let id = open.range(of: #"message_id="([^"]+)""#, options: .regularExpression)
            .map { String(open[$0]).replacingOccurrences(of: #"message_id=""#, with: "").replacingOccurrences(of: "\"", with: "") }
        let text = whole.replacingOccurrences(of: #"(?s)^<channel[^>]*>|</channel>$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, id)
    }

    /// Remove sequências de cor/cursor do terminal (ESC[…m), que aparecem cruas nas saídas de ferramentas.
    static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    }

    private static func clip(_ s: String, _ n: Int) -> String { let t = stripANSI(s); return t.count > n ? String(t.prefix(n)) + "…" : t }
}

/// Lê o fim do transcript (nunca o arquivo todo) e o acompanha enquanto o Claude escreve nele.
@MainActor
final class TranscriptTail: ObservableObject {
    nonisolated static let tailBytes: UInt64 = 400_000
    nonisolated static let maxLines = 120
    nonisolated static let minLines = 30                 // menos que isso: a janela caiu em registros gigantes
    nonisolated static let maxWindow: UInt64 = 8_000_000

    @Published private(set) var lines: [ConvLine] = []
    @Published private(set) var fileMissing = false      // o Claude disse onde está a conversa, mas o arquivo não existe (ainda ou nunca)
    private let url: URL?
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var lastSize: UInt64 = 0
    private var window = TranscriptTail.tailBytes

    /// Só lê arquivos dentro de `allowedRoots` (padrão ~/.claude e ~/.filchr): o caminho vem de um arquivo de eventos local.
    nonisolated static var defaultRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appendingPathComponent(".claude"), home.appendingPathComponent(Legacy.newDirName), home.appendingPathComponent(Legacy.oldDirName)]
    }

    init(path: String, allowedRoots: [URL] = TranscriptTail.defaultRoots) {
        let u = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        url = allowedRoots.contains { u.path.hasPrefix($0.resolvingSymlinksInPath().path + "/") } ? u : nil
        guard let url else { fileMissing = true; return }
        fileMissing = !FileManager.default.fileExists(atPath: url.path)
        reload()
        let fd = open(url.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend], queue: .main)
            src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reloadIfChanged() } }
            src.setCancelHandler { close(fd) }
            src.resume()
            source = src
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadIfChanged() }
        }
    }

    deinit { source?.cancel(); timer?.invalidate() }

    private func reloadIfChanged() {
        if let url { let missing = !FileManager.default.fileExists(atPath: url.path); if missing != fileMissing { fileMissing = missing } }
        guard let url, let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? UInt64, size != lastSize else { return }
        reload()
    }

    private func reload() {
        guard let url, let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        lastSize = size
        // Lê só o fim. Se a janela pegou pouca conversa (um registro gigante, como uma saída enorme de
        // ferramenta, pode ocupá-la quase toda), dobra a janela até juntar linhas suficientes.
        while true {
            let start = size > window ? size - window : 0
            try? h.seek(toOffset: start)
            guard let data = try? h.readToEnd() else { return }
            let parsed = Self.parseTail(data, partialFirst: start > 0)
            if parsed.count >= Self.minLines || start == 0 || window >= Self.maxWindow { lines = parsed; return }
            window *= 2
        }
    }

    /// Separado para ser testável. Descarta a 1ª linha quando o corte caiu no meio dela.
    nonisolated static func parseTail(_ data: Data, partialFirst: Bool) -> [ConvLine] {
        var parts = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if partialFirst, !parts.isEmpty { parts.removeFirst() }
        var out: [ConvLine] = []
        for (i, p) in parts.enumerated() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(p)) as? [String: Any] else { continue }
            out += TranscriptParser.parse(o, fallbackID: "l\(i)")
        }
        return Array(dropDeliveredQueued(out).suffix(maxLines))
    }

    /// Uma linha "na fila" some quando a mensagem real do usuário aparece depois dela (mesmo id de mensagem, ou o mesmo texto).
    nonisolated static func dropDeliveredQueued(_ lines: [ConvLine]) -> [ConvLine] {
        var consumed = Set<Int>()
        var result: [ConvLine] = []
        for (i, l) in lines.enumerated() {
            guard l.queued else { result.append(l); continue }
            let match = lines.indices.first { j in
                j > i && !consumed.contains(j) && lines[j].kind == .user && !lines[j].queued &&
                    (l.messageID != nil ? lines[j].messageID == l.messageID : lines[j].text == l.text)
            }
            if let j = match { consumed.insert(j) } else { result.append(l) }
        }
        return result
    }

    /// Texto normalizado para comparar o que você enviou com o que apareceu no arquivo (espaços e quebras não contam).
    nonisolated static func normalized(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

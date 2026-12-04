import Foundation

/// Uma conversa antiga do Claude Code, lida do arquivo que ele grava em `~/.claude/projects/<pasta>/<id>.jsonl`. Só leitura.
struct ConversationSummary: Identifiable, Equatable {
    let id: String              // o id da sessão (nome do arquivo): é o que `claude --resume` aceita
    let path: String
    let cwd: String             // a pasta onde a conversa foi aberta
    let title: String           // a primeira mensagem sua, numa linha
    let updatedAt: Date
    let bytes: Int

    var project: String { (cwd as NSString).lastPathComponent.isEmpty ? "?" : (cwd as NSString).lastPathComponent }
    /// A conversa como uma sessão encerrada, para o leitor da conversa (que só precisa do arquivo e do nome do projeto).
    var asSession: AgentSession {
        AgentSession(id: id, project: project, cwd: cwd, status: .done, transcript: path, startedAt: updatedAt, updatedAt: updatedAt)
    }
    /// Para o trocador (⌘K): o que se digita para achar.
    var searchText: String { "\(title) \(project)".lowercased() }
}

enum ConversationIndex {
    /// Quanto do começo do arquivo se lê para achar a pasta e a primeira mensagem. Os primeiros registros são ganchos e anexos, às vezes longos.
    static let headBytes = 256 * 1024
    static let titleLimit = 140

    /// Puro: acha a pasta (`cwd`) e a primeira mensagem sua nos registros do começo do arquivo. nil se não há mensagem sua (conversa vazia).
    static func summarize(head: Data, id: String, path: String, modified: Date, bytes: Int, truncated: Bool = false) -> ConversationSummary? {
        var lines = head.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if truncated, !lines.isEmpty { lines.removeLast() }          // a última linha de uma leitura parcial pode estar cortada
        var cwd = ""
        var title: String?
        for (i, raw) in lines.enumerated() {
            guard let record = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { continue }
            if cwd.isEmpty, let c = record["cwd"] as? String, !c.isEmpty { cwd = c }
            if title == nil {
                // Reaproveita o leitor da conversa: ele já sabe pular bastidor, comandos e resultados de ferramenta.
                let first = TranscriptParser.parse(record, fallbackID: "h\(i)").first { $0.kind == .user && !$0.queued }
                if let text = first?.text { title = oneLine(text) }
                else if let command = commandTitle(record) { title = command }      // conversa aberta por um /comando: o comando é o título
            }
            if title != nil, !cwd.isEmpty { break }
        }
        guard let title, !title.isEmpty else { return nil }
        return ConversationSummary(id: id, path: path, cwd: cwd, title: title, updatedAt: modified, bytes: bytes)
    }

    /// "/candidatar vaga X" a partir do registro que o Claude grava ao rodar um comando de barra; nil se o registro não é um.
    static func commandTitle(_ record: [String: Any]) -> String? {
        guard record["type"] as? String == "user", record["isMeta"] as? Bool != true,
              let text = (record["message"] as? [String: Any])?["content"] as? String,
              let name = tagValue("command-name", in: text), !name.isEmpty else { return nil }
        let args = tagValue("command-args", in: text) ?? ""
        let full = args.isEmpty ? name : "\(name) \(args)"
        return oneLine(full)
    }

    private static func tagValue(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"), let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        return String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func oneLine(_ s: String) -> String {
        let flat = s.split(whereSeparator: { $0.isNewline }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > titleLimit ? String(flat.prefix(titleLimit)) + "…" : flat
    }

    /// Lê as conversas de uma pasta de projetos. `cache` evita reler arquivos que não mudaram (chave: caminho + data de modificação + tamanho).
    static func scan(root: URL, cache: inout [String: ConversationSummary?], fm: FileManager = .default) -> [ConversationSummary] {
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var out: [ConversationSummary] = []
        var seen = Set<String>()
        for dir in dirs where (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            for file in files where file.pathExtension == "jsonl" {
                let v = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let modified = v?.contentModificationDate ?? .distantPast, bytes = v?.fileSize ?? 0
                let key = "\(file.path)|\(modified.timeIntervalSince1970)|\(bytes)"
                seen.insert(key)
                if let cached = cache[key] { if let s = cached { out.append(s) }; continue }
                var summary: ConversationSummary?
                if let h = try? FileHandle(forReadingFrom: file) {
                    let data = (try? h.read(upToCount: headBytes)) ?? Data()
                    try? h.close()
                    summary = summarize(head: data, id: file.deletingPathExtension().lastPathComponent, path: file.path, modified: modified, bytes: bytes, truncated: bytes > data.count)
                }
                cache[key] = .some(summary)
                if let summary { out.append(summary) }
            }
        }
        cache = cache.filter { seen.contains($0.key) }               // arquivos que sumiram saem do cache
        return out.sorted { $0.updatedAt > $1.updatedAt }
    }
}

/// O índice das conversas antigas para a tela. A leitura dos arquivos roda fora da thread principal e o resultado vem pronto.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [ConversationSummary] = []
    @Published private(set) var loaded = false
    private var cache: [String: ConversationSummary?] = [:]
    private var inFlight = false
    private var lastRefresh = Date.distantPast
    static let minInterval: TimeInterval = 20
    let root: URL
    private let io = DispatchQueue(label: "filchr.history.io", qos: .utility)

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")) { self.root = root }

    /// Atualiza, no máximo a cada `minInterval` segundos (a não ser com `force`). Chamado ao abrir a pílula ou a tela cheia.
    func refresh(force: Bool = false, now: Date = Date()) {
        guard !inFlight, force || now.timeIntervalSince(lastRefresh) >= Self.minInterval else { return }
        inFlight = true; lastRefresh = now
        let root = root, cache = cache
        io.async { [weak self] in
            var c = cache
            let result = ConversationIndex.scan(root: root, cache: &c)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.cache = c; self.items = result; self.loaded = true; self.inFlight = false
                }
            }
        }
    }

    /// As conversas sem as que ainda estão vivas (essas já estão na lista de sessões).
    func recent(excluding liveIDs: Set<String>, limit: Int = .max) -> [ConversationSummary] {
        Array(items.lazy.filter { !liveIDs.contains($0.id) }.prefix(limit))
    }
}

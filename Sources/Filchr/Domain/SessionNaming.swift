import Foundation

/// O nome de uma conversa na faixa de sessões. Em ordem: o título que o próprio Claude Code grava no arquivo da conversa (`ai-title`, o mesmo do `/resume`),
/// a primeira mensagem do usuário (limpa) e, sem nenhum dos dois, o projeto. Puro: sem tela, sem disco (a leitura fica em `SessionTitleStore`).
enum SessionNaming {
    static let maxLength = 70

    /// O título mais recente num trecho do arquivo da conversa (o Claude Code o regrava ao longo da conversa). `partialFirst`: a primeira linha pode estar cortada.
    static func aiTitle(inTail data: Data, partialFirst: Bool = true) -> String? {
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if partialFirst, !lines.isEmpty { lines.removeFirst() }
        for raw in lines.reversed() {
            guard raw.range(of: Data("\"ai-title\"".utf8)) != nil,
                  let o = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any], o["type"] as? String == "ai-title",
                  let t = o["aiTitle"] as? String else { continue }
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return limit(clean) }
        }
        return nil
    }

    /// A primeira mensagem como nome: sem as marcas de texto colado e de comando, links encurtados (`dev.azure.com/…/7892`), numa linha só.
    /// nil quando não sobra uma frase (só um link, só texto colado, nada).
    static func cleanFirstMessage(_ raw: String) -> String? {
        var s = raw
        s = s.replacingOccurrences(of: "<pasted_content[^>]*>[\\s\\S]*?(</pasted_content>|$)", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "</?[A-Za-z][A-Za-z0-9_-]*[^>]*>", with: " ", options: .regularExpression)
        var onlyLinks = true
        let words = s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map { word -> String in
            let w = String(word)
            if let short = shortURL(w) { return short }
            onlyLinks = false
            return w
        }
        guard !onlyLinks, !words.isEmpty else { return nil }
        let line = words.joined(separator: " ")
        return line.isEmpty ? nil : limit(line)
    }

    /// `https://dev.azure.com/org/proj/_boards/board/t/Eng/Backlog items/?workitem=7892` → `dev.azure.com/…/7892`. Não-link: nil.
    static func shortURL(_ word: String) -> String? {
        guard word.hasPrefix("http://") || word.hasPrefix("https://"), let url = URL(string: word), let host = url.host else { return nil }
        let last = (url.query.flatMap { q in q.split(separator: "&").last.flatMap { $0.split(separator: "=").last.map(String.init) } })
            ?? url.pathComponents.last(where: { $0 != "/" })
        let tail = last.map { $0.count > 24 ? String($0.prefix(24)) + "…" : $0 }
        return tail.map { "\(host)/…/\($0)" } ?? host
    }

    /// O nome que o card mostra: `ai` vale mais que `first`; sem nenhum dos dois, nil (o card usa o projeto).
    static func resolve(aiTitle: String?, firstMessage: String?) -> String? {
        if let t = aiTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        return firstMessage.flatMap(cleanFirstMessage)
    }

    private static func limit(_ s: String) -> String { s.count > maxLength ? String(s.prefix(maxLength - 1)) + "…" : s }
}

/// Os nomes das conversas vivas, lidos do arquivo de cada uma (só dentro de ~/.claude), fora da thread principal e com cache pela data e o tamanho do arquivo.
@MainActor
final class SessionTitleStore: ObservableObject {
    @Published private(set) var titles: [String: String] = [:]          // id da sessão → nome (ausente: usa o projeto)
    private var seen: [String: String] = [:]                              // id → "caminho|data|tamanho" da última leitura
    private var lastCheck: [String: Date] = [:]
    private let queue = DispatchQueue(label: "filchr.session-titles", qos: .utility)
    private let roots: [URL]
    static let minInterval: TimeInterval = 5

    init(allowedRoots: [URL] = TranscriptTail.defaultRoots) { roots = allowedRoots }

    func title(for session: AgentSession) -> String? { titles[session.id] }

    /// Define o nome de uma sessão sem passar pelo arquivo (os testes usam).
    func set(_ name: String?, for id: String) { titles[id] = name }

    func refresh(_ sessions: [AgentSession], now: Date = .now) {
        let live = Set(sessions.map(\.id))
        if titles.keys.contains(where: { !live.contains($0) }) { titles = titles.filter { live.contains($0.key) } }
        for s in sessions where !s.transcript.isEmpty {
            if let t = lastCheck[s.id], now.timeIntervalSince(t) < Self.minInterval { continue }
            lastCheck[s.id] = now
            let id = s.id, path = s.transcript, roots = roots, known = seen[id]
            queue.async { [weak self] in
                guard let r = Self.read(path: path, allowedRoots: roots, known: known) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self else { return }
                    self.seen[id] = r.key
                    if let name = r.name { if self.titles[id] != name { self.titles[id] = name } } else if self.titles[id] != nil { self.titles[id] = nil }
                } }
            }
        }
    }

    /// Lê o nome de um arquivo de conversa. nil = nada a atualizar (fora da pasta permitida, ou o arquivo não mudou desde `known`).
    nonisolated static func read(path: String, allowedRoots: [URL], known: String?) -> (key: String, name: String?)? {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard allowedRoots.contains(where: { url.path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int, let modified = attrs[.modificationDate] as? Date else { return nil }
        let key = "\(url.path)|\(modified.timeIntervalSince1970)|\(size)"
        if key == known { return nil }
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        // O título do Claude: do fim para o começo, em janelas maiores (64 KB, 512 KB, o arquivo todo até 8 MB).
        var ai: String?
        for window in [65_536, 524_288, 8_388_608] {
            let start = max(0, size - window)
            try? h.seek(toOffset: UInt64(start))
            let data = (try? h.read(upToCount: size - start)) ?? Data()
            ai = SessionNaming.aiTitle(inTail: data, partialFirst: start > 0)
            if ai != nil || start == 0 { break }
        }
        if let ai { return (key, SessionNaming.resolve(aiTitle: ai, firstMessage: nil)) }
        // Sem título ainda: a primeira mensagem (o mesmo leitor do histórico).
        try? h.seek(toOffset: 0)
        let head = (try? h.read(upToCount: ConversationIndex.headBytes)) ?? Data()
        let first = ConversationIndex.summarize(head: head, id: "x", path: url.path, modified: modified, bytes: size, truncated: size > head.count)?.title
        return (key, SessionNaming.resolve(aiTitle: nil, firstMessage: first))
    }
}

import Foundation

/// Um comentário do dono numa linha do diff, para o Claude corrigir. Guarda o texto da linha: o diff muda depois (o Claude edita), e o trecho
/// citado é o que o Claude usa para achar o lugar quando o número não vale mais.
struct ReviewComment: Codable, Equatable, Identifiable {
    enum Side: String, Codable { case new, old }
    var id = UUID()
    var path: String
    var side: Side
    var line: Int
    var endLine: Int
    var quote: [String]            // até 3 linhas, na ordem do arquivo
    var text: String
    var createdAt = Date()
    var sentAt: Date?

    var isSent: Bool { sentAt != nil }
    var rangeLabel: String {
        let n = side == .old ? "antiga " : ""
        return endLine > line ? "linhas \(n)\(line)–\(endLine)" : "linha \(n)\(line)"
    }
}

/// Onde o comentário está agora, depois de o diff ser lido de novo.
enum ReviewAnchor: Equatable {
    case ok, moved(to: Int), stale

    /// Procura o trecho citado no diff atual, do mesmo lado: na mesma linha vale; em outra, pega a mais próxima; sem achar, desatualizado.
    static func reconcile(_ c: ReviewComment, in file: FileDiff) -> ReviewAnchor {
        guard let first = c.quote.first else { return .ok }
        let candidates = file.hunks.flatMap(\.lines).compactMap { l -> Int? in
            let n = c.side == .new ? l.newNumber : l.oldNumber
            guard let n, l.text.trimmingCharacters(in: .whitespaces) == first.trimmingCharacters(in: .whitespaces) else { return nil }
            return n
        }
        if candidates.contains(c.line) { return .ok }
        guard let near = candidates.min(by: { abs($0 - c.line) < abs($1 - c.line) }) else { return .stale }
        return .moved(to: near)
    }
}

enum ReviewFormatter {
    /// Como a mensagem chega: o canal do Claude leva várias linhas; o terminal do Filchr e o Orca viram uma linha só (e cortam em 2000).
    enum Style { case multiline, oneLine }
    static let multilineLimit = 4_000
    static let oneLineLimit = 1_800

    static func limit(_ s: Style) -> Int { s == .multiline ? multilineLimit : oneLineLimit }

    static func message(_ comments: [ReviewComment], style: Style, staleIDs: Set<UUID> = []) -> String {
        let n = comments.count
        let head = "Revisão do diff (\(n) \(n == 1 ? "comentário" : "comentários")). Responda a cada um e ajuste o código:"
        func quote(_ c: ReviewComment) -> String {
            c.quote.prefix(3).map { String($0.trimmingCharacters(in: .whitespaces).prefix(140)) }.joined(separator: style == .multiline ? "\n            " : " ⏎ ")
        }
        func place(_ c: ReviewComment) -> String { "\(c.path), \(c.rangeLabel)" + (staleIDs.contains(c.id) ? " (a linha mudou depois do comentário)" : "") }
        switch style {
        case .multiline:
            let body = comments.enumerated().map { i, c in
                "\(i + 1). \(place(c))\n   Trecho: \(quote(c))\n   Comentário: \(c.text.trimmingCharacters(in: .whitespacesAndNewlines))"
            }.joined(separator: "\n\n")
            return head + "\n\n" + body
        case .oneLine:
            let body = comments.enumerated().map { i, c in
                "[\(i + 1)] \(place(c)), trecho «\(quote(c))»: \(oneLine(c.text))"
            }.joined(separator: " | ")
            return head + " " + body
        }
    }

    /// Mensagem curta que aponta para o arquivo com a revisão inteira (quando não cabe na mensagem).
    static func pointer(to path: String, count: Int) -> String {
        "Revisão do diff com \(count) \(count == 1 ? "comentário" : "comentários"). Responda a cada um e ajuste o código. O arquivo com a revisão inteira está em (leia com a ferramenta de leitura): \(path)"
    }

    static func fits(_ text: String, style: Style) -> Bool { text.count <= limit(style) }

    private static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Qual sessão recebe a revisão de um diff: as que trabalham na pasta do repositório (ou dentro dela), as ativas primeiro e, entre elas, a mais recente.
enum ReviewDestination {
    static func candidates(repo: String, sessions: [AgentSession]) -> [AgentSession] {
        let base = repo.hasSuffix("/") ? String(repo.dropLast()) : repo
        return sessions.filter { !$0.cwd.isEmpty && ($0.cwd == base || $0.cwd.hasPrefix(base + "/")) }
            .sorted { a, b in
                let (ra, rb) = (a.status == .done ? 1 : 0, b.status == .done ? 1 : 0)
                return ra != rb ? ra < rb : a.updatedAt > b.updatedAt
            }
    }
}

/// Rascunhos de revisão no disco (`~/.filchr/reviews/`), um arquivo por repositório: fechar o app não perde os comentários.
struct ReviewStore {
    var dir: URL = HookCommand.dir.appendingPathComponent("reviews")

    func url(for repo: String) -> URL {
        let safe = String(repo.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }.suffix(120))
        return dir.appendingPathComponent(safe + ".json")
    }

    func load(repo: String) -> [ReviewComment] {
        guard let d = try? Data(contentsOf: url(for: repo)) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode([ReviewComment].self, from: d)) ?? []
    }

    func save(_ comments: [ReviewComment], repo: String) {
        let u = url(for: repo)
        guard !comments.isEmpty else { try? FileManager.default.removeItem(at: u); return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(comments) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? d.write(to: u, options: .atomic)
    }

    /// A revisão inteira em Markdown, para quando a mensagem não cabe. Devolve o caminho.
    func writeSent(_ comments: [ReviewComment], staleIDs: Set<UUID>, now: Date = .now) -> URL? {
        let sentDir = dir.appendingPathComponent("sent")
        try? FileManager.default.createDirectory(at: sentDir, withIntermediateDirectories: true)
        let name = String(Int(now.timeIntervalSince1970 * 1000)) + ".md"
        let u = sentDir.appendingPathComponent(name)
        let text = ReviewFormatter.message(comments, style: .multiline, staleIDs: staleIDs) + "\n"
        do { try text.write(to: u, atomically: true, encoding: .utf8); return u } catch { return nil }
    }
}

import Foundation

/// O que o Claude vai gravar, para você ler ANTES de aprovar um Edit, MultiEdit ou Write.
/// O hook monta isto a partir do `tool_input` (com limites, para o events.jsonl não inchar) e a mini o desenha como diff.
/// Só texto que já passa pelo hook; nada é lido do disco.
struct ApprovalPreview: Equatable {
    struct Piece: Equatable { var old: String; var new: String }

    var path: String
    var isNewFile: Bool            // Write: o conteúdo inteiro é "adicionado" (não lemos o arquivo atual)
    var pieces: [Piece]
    var omittedPieces: Int         // edições do MultiEdit que não couberam no limite

    enum Limits {
        static let maxPieces = 3
        static let maxChars = 2_000          // por lado de cada trecho; o resto vira "…"
    }

    // MARK: Entrada (hook)

    /// nil = a ferramenta não tem o que mostrar (Bash, Read…) ou o `tool_input` veio sem o que precisamos.
    static func make(tool: String, input: [String: Any]) -> ApprovalPreview? {
        guard let path = input["file_path"] as? String else { return nil }
        let shown = path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        switch tool {
        case "Edit":
            guard let o = input["old_string"] as? String, let n = input["new_string"] as? String else { return nil }
            return ApprovalPreview(path: shown, isNewFile: false, pieces: [Piece(old: clip(o), new: clip(n))], omittedPieces: 0)
        case "MultiEdit":
            guard let edits = input["edits"] as? [[String: Any]], !edits.isEmpty else { return nil }
            let pieces = edits.prefix(Limits.maxPieces).compactMap { e -> Piece? in
                guard let o = e["old_string"] as? String, let n = e["new_string"] as? String else { return nil }
                return Piece(old: clip(o), new: clip(n))
            }
            return pieces.isEmpty ? nil : ApprovalPreview(path: shown, isNewFile: false, pieces: pieces, omittedPieces: max(edits.count - pieces.count, 0))
        case "Write":
            guard let c = input["content"] as? String else { return nil }
            return ApprovalPreview(path: shown, isNewFile: true, pieces: [Piece(old: "", new: clip(c))], omittedPieces: 0)
        default:
            return nil
        }
    }

    private static func clip(_ s: String) -> String { s.count > Limits.maxChars ? String(s.prefix(Limits.maxChars)) + "…" : s }

    // MARK: JSON (eventos)

    var json: [String: Any] {
        ["path": path, "new": isNewFile, "more": omittedPieces, "pieces": pieces.map { ["o": $0.old, "n": $0.new] }]
    }

    init(path: String, isNewFile: Bool, pieces: [Piece], omittedPieces: Int) {
        self.path = path; self.isNewFile = isNewFile; self.pieces = pieces; self.omittedPieces = omittedPieces
    }

    init?(json: [String: Any]?) {
        guard let j = json, let path = j["path"] as? String, let raw = j["pieces"] as? [[String: Any]] else { return nil }
        let pieces = raw.compactMap { p -> Piece? in
            guard let o = p["o"] as? String, let n = p["n"] as? String else { return nil }
            return Piece(old: o, new: n)
        }
        guard !pieces.isEmpty else { return nil }
        self.init(path: path, isNewFile: j["new"] as? Bool ?? false, pieces: pieces, omittedPieces: j["more"] as? Int ?? 0)
    }

    // MARK: Saída (mini)

    struct Rendered: Equatable {
        var lines: [DiffLine]
        var added: Int
        var removed: Int
        var hidden: Int            // linhas de diff que não couberam em `maxLines`
        var omittedPieces: Int
    }

    /// As linhas do diff, com no máximo `maxLines` (o resto vira `hidden`). Cada edição ganha 1 linha de contexto em volta.
    func render(maxLines: Int = 6) -> Rendered {
        var all: [DiffLine] = []
        var added = 0, removed = 0
        for p in pieces {
            if isNewFile {
                let ls = Self.split(p.new)
                added += ls.count
                all += ls.enumerated().map { DiffLine(kind: .added, oldNumber: nil, newNumber: $0.offset + 1, text: $0.element) }
            } else if let d = TextDiff.fileDiff(old: p.old, new: p.new, path: path, context: 1) {
                added += d.added; removed += d.removed
                all += d.hunks.flatMap(\.lines)
            }
        }
        // Linhas só de contexto ocupam o espaço da mini sem informar: mostra primeiro as que mudam.
        let changed = all.filter { $0.kind != .context }
        let shown = changed.count >= maxLines ? Array(changed.prefix(maxLines)) : Self.fill(all, maxLines: maxLines)
        return Rendered(lines: Self.elideCommonPrefix(shown), added: added, removed: removed, hidden: max(added + removed - shown.filter { $0.kind != .context }.count, 0), omittedPieces: omittedPieces)
    }

    /// Linha removida seguida da adicionada que só difere lá no fim: a mini é estreita e corta à direita, escondendo justamente o que mudou.
    /// Troca o começo igual por "…" nas duas (mantendo um pouco de contexto antes da diferença).
    static func elideCommonPrefix(_ lines: [DiffLine], keep: Int = 14, minPrefix: Int = 28) -> [DiffLine] {
        var out = lines
        var i = 0
        while i < out.count {
            guard out[i].kind == .removed else { i += 1; continue }
            var r = i; while r < out.count, out[r].kind == .removed { r += 1 }
            var a = r; while a < out.count, out[a].kind == .added { a += 1 }
            let n = min(r - i, a - r)
            for k in 0..<n {
                let (old, new) = (Array(out[i + k].text), Array(out[r + k].text))
                var common = 0
                while common < min(old.count, new.count), old[common] == new[common] { common += 1 }
                guard common >= minPrefix else { continue }
                let cut = common - keep
                out[i + k] = DiffLine(kind: .removed, oldNumber: out[i + k].oldNumber, newNumber: nil, text: "…" + String(old[cut...]))
                out[r + k] = DiffLine(kind: .added, oldNumber: nil, newNumber: out[r + k].newNumber, text: "…" + String(new[cut...]))
            }
            i = a
        }
        return out
    }

    /// Mantém a ordem original, cortando no limite (o contexto fica enquanto couber).
    private static func fill(_ all: [DiffLine], maxLines: Int) -> [DiffLine] { Array(all.prefix(maxLines)) }

    private static func split(_ s: String) -> [String] {
        var l = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if l.last == "" { l.removeLast() }
        return l
    }
}

extension ApprovalPreview {
    /// A prévia do pedido da vez (o primeiro da fila, o mesmo que a mini mostra). nil = não há, ou não tem o que ler.
    static func forMini(sessions: [AgentSession], maxLines: Int = 6) -> (path: String, rendered: Rendered)? {
        let next = sessions.filter { $0.status == .waitingApproval }.min { ($0.askedAt ?? .distantFuture) < ($1.askedAt ?? .distantFuture) }
        guard let next, !next.manual, let p = next.preview else { return nil }
        let r = p.render(maxLines: maxLines)
        return r.lines.isEmpty ? nil : (p.path, r)
    }
}

import Foundation

/// Textos e regras de apresentação de mudanças e diffs. Puro: as duas telas (pílula e tela cheia) só desenham o que sai daqui.
enum DiffPresentation {
    /// Uma linha da lista de mudanças: o status do `git status` com o +/− do `numstat`.
    struct Row: Equatable {
        let code: String
        let path: String
        let added: Int?              // nil = sem contagem (arquivo novo fora do git ou binário)
        let removed: Int?
        let isBinary: Bool
        var untracked: Bool { code == "?" }
        /// O git lista uma pasta nova inteira como "dir/".
        var isFolder: Bool { path.hasSuffix("/") }
        private var trimmed: String { isFolder ? String(path.dropLast()) : path }
        var directory: String { trimmed.contains("/") ? (trimmed as NSString).deletingLastPathComponent + "/" : "" }
        var name: String { (trimmed as NSString).lastPathComponent + (isFolder ? "/" : "") }
    }

    static func rows(changes: [GitChange], stats: [String: FileStat]?, limit: Int = DiffLimits.maxListedChanges) -> [Row] {
        changes.prefix(limit).map { c in
            let s = stats?[c.path]
            return Row(code: c.code, path: c.path, added: s?.added, removed: s?.removed, isBinary: s?.isBinary ?? false)
        }
    }

    /// "+12 −3", "novo" (fora do git) ou "binário".
    static func countsText(_ r: Row) -> String {
        if r.isFolder { return "pasta" }
        if r.isBinary { return "binário" }
        guard let a = r.added, let d = r.removed else { return r.untracked ? "novo" : "" }
        return "+\(a) −\(d)"
    }

    /// Totais da lista. Binários e arquivos fora do git não entram na soma.
    static func totals(_ rows: [Row]) -> (added: Int, removed: Int) {
        rows.reduce((0, 0)) { ($0.0 + ($1.added ?? 0), $0.1 + ($1.removed ?? 0)) }
    }

    /// "5 arquivos · +140 −41"
    static func summary(count: Int, rows: [Row]) -> String {
        let t = totals(rows)
        let files = count == 1 ? "1 arquivo" : "\(count) arquivos"
        return t.added + t.removed == 0 ? files : "\(files) · +\(t.added) −\(t.removed)"
    }

    /// "Mostrando 500 de 1.842 mudanças" quando a lista foi cortada.
    static func listCut(shown: Int, total: Int) -> String? {
        total > shown ? "Mostrando \(shown) de \(total.formatted(.number.locale(Locale(identifier: "pt_BR")))) mudanças" : nil
    }

    /// O aviso que vai no lugar das linhas (ou sob elas) em casos especiais do diff; nil = o diff aparece normal.
    static func notice(for f: FileDiff) -> String? {
        if f.isBinary { return "Arquivo binário. O Filchr não mostra diff de binário." }
        if f.kind == .renamed, f.hasNoLines { return "Renomeado, sem alterações de conteúdo." }
        if f.hasNoLines { return f.kind == .added ? "Arquivo novo e vazio." : "Sem alterações de conteúdo (só o modo do arquivo mudou)." }
        if f.hiddenLines > 0 { return "Mostrando as primeiras \(DiffLimits.maxDiffLines.formatted(.number.locale(Locale(identifier: "pt_BR")))) linhas; mais \(f.hiddenLines.formatted(.number.locale(Locale(identifier: "pt_BR")))) não exibidas." }
        return nil
    }

    static func title(for f: FileDiff) -> String {
        f.kind == .renamed ? "\(f.oldPath ?? "?") → \(f.path)" : f.path
    }
}

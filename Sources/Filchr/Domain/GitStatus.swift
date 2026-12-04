import Foundation

/// O que mudou numa pasta que é repositório: arquivos alterados e quantos commits há à frente do remoto. Só leitura.
struct GitChange: Equatable {
    let code: String      // M modificado, A novo no git, D apagado, R renomeado, U conflito, ? ainda fora do git
    let path: String
}

struct GitStatus: Equatable {
    var changes: [GitChange] = []
    var ahead = 0
    var behind = 0
    var changed: Int { changes.count }
    var isClean: Bool { changes.isEmpty && ahead == 0 }
}

/// Lê a saída de `git status --porcelain=v1 -b`. Pura: os testes não precisam de repositório.
enum GitStatusParser {
    static func parse(_ output: String) -> GitStatus {
        var s = GitStatus()
        for raw in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if line.hasPrefix("## ") { (s.ahead, s.behind) = counts(in: line); continue }
            guard line.count > 3 else { continue }
            let xy = line.prefix(2), path = String(line.dropFirst(3))
            s.changes.append(GitChange(code: code(String(xy)), path: GitPath.unquote(path)))
        }
        return s
    }

    /// "## main...origin/main [ahead 2, behind 1]"
    private static func counts(in header: String) -> (Int, Int) {
        guard let open = header.firstIndex(of: "["), let close = header.firstIndex(of: "]"), open < close else { return (0, 0) }
        var ahead = 0, behind = 0
        for part in header[header.index(after: open)..<close].split(separator: ",") {
            let words = part.split(separator: " ")
            guard words.count == 2, let n = Int(words[1]) else { continue }
            if words[0] == "ahead" { ahead = n } else if words[0] == "behind" { behind = n }
        }
        return (ahead, behind)
    }

    private static func code(_ xy: String) -> String {
        if xy == "??" { return "?" }
        if xy.contains("U") || xy == "AA" || xy == "DD" { return "U" }
        let first = xy.first(where: { $0 != " " }).map(String.init) ?? "M"
        return first == "C" ? "A" : first
    }
}

enum GitStatusReader {
    /// Roda `git status` na pasta, pelo mesmo ponto de execução de todo `git` do Filchr (`GitProcess`: sem lock, sem fsmonitor, com tempo limite).
    /// Mexe em processo e disco: chamar fora da thread principal. nil = não é repositório, git ausente, saída grande demais ou demorou demais.
    nonisolated static func read(repo: String, timeout: TimeInterval = 5) -> GitStatus? {
        guard let r = GitProcess.run(repo: repo, ["status", "--porcelain=v1", "-b", "--no-renames"], timeout: timeout, maxBytes: 16_000_000),
              r.status == 0, !r.truncated else { return nil }
        return GitStatusParser.parse(String(decoding: r.stdout, as: UTF8.self))
    }
}

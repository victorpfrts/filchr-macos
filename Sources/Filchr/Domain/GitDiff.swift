import Foundation

/// Limites da leitura de mudanças, diffs e arquivos (ADR 2026-10-07). Um só lugar para ajustar; as telas só consultam.
enum DiffLimits {
    static let maxListedChanges = 500          // linhas na lista de mudanças
    static let maxDiffLines = 2_000            // linhas de diff guardadas por arquivo
    static let maxLineLength = 2_000           // caracteres por linha; o resto vira "…"
    static let maxOutputBytes = 4_000_000      // saída do git lida de uma vez; acima disso a leitura é cortada
}

enum DiffLineKind: Equatable { case context, added, removed }

struct DiffLine: Equatable {
    let kind: DiffLineKind
    let oldNumber: Int?          // nil em linha adicionada
    let newNumber: Int?          // nil em linha removida
    let text: String
}

struct DiffHunk: Equatable {
    let header: String           // "@@ -10,6 +10,9 @@ struct GitStatus"
    var lines: [DiffLine] = []
}

enum FileChangeKind: Equatable { case modified, added, deleted, renamed }

/// O diff de um arquivo. Os totais contam todas as linhas, mesmo as que passaram do limite e não foram guardadas.
struct FileDiff: Equatable {
    var path: String
    var oldPath: String? = nil             // só em renomeado
    var kind: FileChangeKind = .modified
    var isBinary = false
    var hunks: [DiffHunk] = []
    var added = 0
    var removed = 0
    var hiddenLines = 0                    // linhas além de `maxDiffLines`, não guardadas

    /// Mudou só o modo (permissão) ou o arquivo novo está vazio: não há linhas para mostrar.
    var hasNoLines: Bool { hunks.isEmpty && !isBinary }
}

/// Lê a saída de `git diff` (formato unificado). Pura: os testes não precisam de repositório.
enum GitDiffParser {
    static func parse(_ output: String, maxLines: Int = DiffLimits.maxDiffLines, maxLineLength: Int = DiffLimits.maxLineLength) -> [FileDiff] {
        var files: [FileDiff] = []
        var current: FileDiff?
        var hunk: DiffHunk?
        var oldNumber = 0, newNumber = 0, oldLeft = 0, newLeft = 0
        var kept = 0
        var pendingOld: String?

        func flushHunk() { if let h = hunk { current?.hunks.append(h) }; hunk = nil; oldLeft = 0; newLeft = 0 }
        func flushFile() { flushHunk(); if let c = current { files.append(c) }; current = nil; kept = 0; pendingOld = nil }

        func add(_ kind: DiffLineKind, _ body: Substring) {
            switch kind {
            case .added: current?.added += 1
            case .removed: current?.removed += 1
            case .context: break
            }
            guard kept < maxLines else { current?.hiddenLines += 1; return }
            kept += 1
            var text = String(body)
            if text.utf8.count > maxLineLength { text = String(text.prefix(maxLineLength)) + "…" }
            let line = DiffLine(kind: kind,
                                oldNumber: kind == .added ? nil : oldNumber,
                                newNumber: kind == .removed ? nil : newNumber,
                                text: text)
            hunk?.lines.append(line)
        }

        var all = output.split(separator: "\n", omittingEmptySubsequences: false)
        if all.last?.isEmpty == true { all.removeLast() }          // a quebra final da saída não é uma linha de contexto vazia
        for l in all {
            // Dentro de um bloco, o cabeçalho diz quantas linhas faltam: assim uma linha "-- x" removida não é confundida com "--- a/x".
            if hunk != nil, oldLeft > 0 || newLeft > 0 {
                if l.hasPrefix("\\") { continue }                  // "\ No newline at end of file"
                switch l.first {
                case "+": add(.added, l.dropFirst()); newNumber += 1; newLeft -= 1; continue
                case "-": add(.removed, l.dropFirst()); oldNumber += 1; oldLeft -= 1; continue
                case " ": add(.context, l.dropFirst()); oldNumber += 1; newNumber += 1; oldLeft -= 1; newLeft -= 1; continue
                case nil: add(.context, ""); oldNumber += 1; newNumber += 1; oldLeft -= 1; newLeft -= 1; continue      // linha vazia: contexto sem o espaço
                default: flushHunk()                              // saída torta: sai do bloco e trata como cabeçalho
                }
            }
            if l.hasPrefix("diff --git ") {
                flushFile()
                current = FileDiff(path: pathFromGitHeader(String(l.dropFirst("diff --git ".count))))
            } else if current != nil {
                if l.hasPrefix("@@ ") {
                    flushHunk()
                    if let r = hunkRanges(l) {
                        oldNumber = r.oldStart; newNumber = r.newStart; oldLeft = r.oldCount; newLeft = r.newCount
                        hunk = DiffHunk(header: String(l))
                    }
                } else if l.hasPrefix("new file mode") { current?.kind = .added }
                else if l.hasPrefix("deleted file mode") { current?.kind = .deleted }
                else if l.hasPrefix("rename from ") { current?.oldPath = GitPath.unquote(String(l.dropFirst("rename from ".count))); current?.kind = .renamed }
                else if l.hasPrefix("rename to ") { current?.path = GitPath.unquote(String(l.dropFirst("rename to ".count))) }
                else if l.hasPrefix("Binary files ") || l.hasPrefix("GIT binary patch") { current?.isBinary = true }
                else if l.hasPrefix("--- ") { pendingOld = filePath(String(l.dropFirst(4)), prefix: "a/") }
                else if l.hasPrefix("+++ ") {
                    if let new = filePath(String(l.dropFirst(4)), prefix: "b/") { current?.path = new }
                    else if let old = pendingOld { current?.path = old }          // apagado: "+++ /dev/null"
                }
            }
        }
        flushFile()
        return files
    }

    /// "@@ -10,6 +10,9 @@ contexto": começo e tamanho de cada lado (tamanho omitido vale 1).
    private static func hunkRanges(_ line: Substring) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
        guard parts.count >= 3, parts[0] == "@@", parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func range(_ s: Substring) -> (Int, Int)? {
            let p = s.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let start = p.first.flatMap({ Int($0) }) else { return nil }
            guard p.count > 1 else { return (start, 1) }
            return Int(p[1]).map { (start, $0) }
        }
        guard let o = range(parts[1]), let n = range(parts[2]) else { return nil }
        return (o.0, o.1, n.0, n.1)
    }

    /// "a/dir/x.swift b/dir/x.swift" → "dir/x.swift". O caminho certo é refeito depois pelas linhas "---" e "+++".
    private static func pathFromGitHeader(_ rest: String) -> String {
        if let r = rest.range(of: " \"b/", options: .backwards) { return strip(GitPath.unquote(String(rest[rest.index(after: r.lowerBound)...])), prefix: "b/") }
        if let r = rest.range(of: " b/", options: .backwards) { return String(rest[r.upperBound...]) }
        return rest
    }

    /// Caminho de uma linha "---" ou "+++": nil para /dev/null. O git põe um tab depois de caminhos com espaço.
    private static func filePath(_ raw: String, prefix: String) -> String? {
        var s = raw
        if !s.hasPrefix("\""), let tab = s.firstIndex(of: "\t") { s = String(s[..<tab]) }
        s = GitPath.unquote(s)
        if s == "/dev/null" { return nil }
        return strip(s, prefix: prefix)
    }

    private static func strip(_ s: String, prefix: String) -> String { s.hasPrefix(prefix) ? String(s.dropFirst(prefix.count)) : s }

}

/// Quanto cada arquivo mudou, vindo de `git diff --numstat -z`. `added`/`removed` nil = binário.
struct FileStat: Equatable {
    let path: String
    let added: Int?
    let removed: Int?
    var isBinary: Bool { added == nil }
}

/// A letra de status de cada arquivo (A novo, M modificado, D apagado), de `git diff-tree --name-status -z`: registros "letra\0caminho\0".
enum GitNameStatusParser {
    static func parse(_ output: String) -> [String: Character] {
        var out: [String: Character] = [:]
        let parts = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        var i = 0
        while i + 1 < parts.count {
            if let letter = parts[i].first { out[parts[i + 1]] = letter }
            i += 2
        }
        return out
    }
}

enum GitNumstatParser {
    /// Registros "adicionadas\tremovidas\tcaminho" separados por NUL (sem renomeação: caminho sempre inteiro).
    static func parse(_ output: String) -> [String: FileStat] {
        var stats: [String: FileStat] = [:]
        for record in output.split(separator: "\0", omittingEmptySubsequences: true) {
            let parts = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let path = String(parts[2]).trimmingCharacters(in: .newlines)
            stats[path] = FileStat(path: path, added: Int(parts[0]), removed: Int(parts[1]))
        }
        return stats
    }
}

/// Caminhos como o git imprime: com aspas em C quando há espaço, tab, aspas ou caracteres não ASCII (conforme `core.quotepath`).
enum GitPath {
    /// Desfaz as aspas em C que o git põe em caminhos com caracteres especiais ("a\tb", "\"x\"").
    static func unquote(_ s: String) -> String {
        guard s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") else { return s }
        var out = "", escaped = false
        var octal = "", bytes: [UInt8] = []
        func flushBytes() { if !bytes.isEmpty { out += String(decoding: bytes, as: UTF8.self); bytes = [] } }
        for ch in s.dropFirst().dropLast() {
            if !octal.isEmpty {
                if ch.isNumber, octal.count < 3 { octal.append(ch); if octal.count == 3 { bytes.append(UInt8(octal, radix: 8) ?? 63); octal = "" }; continue }
                bytes.append(UInt8(octal, radix: 8) ?? 63); octal = ""
            }
            if escaped {
                escaped = false
                switch ch {
                case "t": flushBytes(); out.append("\t")
                case "n": flushBytes(); out.append("\n")
                case "0"..."7": octal = String(ch)
                default: flushBytes(); out.append(ch)
                }
            } else if ch == "\\" { escaped = true }
            else { flushBytes(); out.append(ch) }
        }
        if !octal.isEmpty { bytes.append(UInt8(octal, radix: 8) ?? 63) }
        flushBytes()
        return out
    }
}

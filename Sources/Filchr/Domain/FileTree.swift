import Foundation

/// Uma linha da árvore de arquivos de um projeto, já achatada para a lista.
struct FileTreeRow: Equatable, Identifiable {
    let path: String             // relativo à raiz do projeto; pastas sem barra no fim
    let name: String
    let depth: Int
    let isFolder: Bool
    let isOpen: Bool
    let hasChanges: Bool         // arquivo com mudança no git, ou pasta que tem algum
    var status: String? = nil    // arquivo com mudança: a letra do git (M, A, D, ? …)
    var added: Int? = nil        // o +/− do arquivo mudado (nil = sem contagem)
    var removed: Int? = nil
    var changeCount = 0          // pasta: quantos arquivos mudados há dentro dela
    var id: String { (isFolder ? "d|" : "f|") + path }
}

/// A árvore a partir da lista plana de caminhos. Pura: pastas primeiro, depois arquivos, em ordem alfabética sem ligar para maiúsculas.
enum FileTree {
    /// `changed`: caminhos que o git diz mudados (uma pasta nova vem como "dir/"). `details`: status e +/− de cada um. `onlyChanges`: só o que mudou, com as pastas abertas até lá.
    static func rows(paths allPaths: [String], expanded openFolders: Set<String>, changed: Set<String> = [], details: [String: DiffPresentation.Row] = [:], onlyChanges: Bool = false) -> [FileTreeRow] {
        let dirs = changed.filter { $0.hasSuffix("/") }
        var changedFiles = Set<String>()
        for p in allPaths where changed.contains(p) || dirs.contains(where: { p.hasPrefix($0) }) { changedFiles.insert(p) }
        var folderCounts: [String: Int] = [:]
        for c in changedFiles {
            var p = ""
            for part in c.split(separator: "/").dropLast() { p = p.isEmpty ? String(part) : p + "/" + String(part); folderCounts[p, default: 0] += 1 }
        }
        let paths = onlyChanges ? allPaths.filter(changedFiles.contains) : allPaths
        let expanded = onlyChanges ? Set(folderCounts.keys) : openFolders

        var folders: [String: Set<String>] = [:]      // pasta → subpastas (caminho inteiro)
        var files: [String: [String]] = [:]           // pasta → arquivos (caminho inteiro)
        for path in paths {
            let parts = path.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { continue }
            var parent = ""
            for (i, part) in parts.enumerated() {
                let full = parent.isEmpty ? part : parent + "/" + part
                if i == parts.count - 1 { files[parent, default: []].append(full) }
                else { folders[parent, default: []].insert(full) }
                parent = full
            }
        }
        var out: [FileTreeRow] = []
        func emit(_ dir: String, depth: Int) {
            for f in (folders[dir] ?? []).sorted(by: ordered) {
                let open = expanded.contains(f), n = folderCounts[f] ?? 0
                out.append(FileTreeRow(path: f, name: (f as NSString).lastPathComponent, depth: depth, isFolder: true, isOpen: open, hasChanges: n > 0, changeCount: n))
                if open { emit(f, depth: depth + 1) }
            }
            for f in (files[dir] ?? []).sorted(by: ordered) {
                let isChanged = changedFiles.contains(f), d = details[f]
                out.append(FileTreeRow(path: f, name: (f as NSString).lastPathComponent, depth: depth, isFolder: false, isOpen: false, hasChanges: isChanged,
                                       status: isChanged ? (d?.code ?? (changed.contains(f) ? "M" : "?")) : nil, added: d?.added, removed: d?.removed))
            }
        }
        emit("", depth: 0)
        return out
    }

    private static func ordered(_ a: String, _ b: String) -> Bool {
        (a as NSString).lastPathComponent.localizedCaseInsensitiveCompare((b as NSString).lastPathComponent) == .orderedAscending
    }
}

/// Casamento aproximado do ⌘P ("abrir arquivo por nome"). Puro.
enum FuzzyMatch {
    /// Os caminhos que contêm as letras da busca em ordem, do melhor para o pior. Busca vazia devolve os primeiros.
    static func rank(query: String, paths: [String], limit: Int = 50) -> [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return Array(paths.prefix(limit)) }
        var scored: [(path: String, score: Int)] = []
        for p in paths {
            if let s = score(q, p) { scored.append((p, s)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path }
        return scored.prefix(limit).map(\.path)
    }

    static func score(_ q: String, _ path: String) -> Int? {
        let lower = path.lowercased()
        let name = (lower as NSString).lastPathComponent
        var score = 0
        if name == q { score += 400 }
        else if name.hasPrefix(q) { score += 300 }
        else if name.contains(q) { score += 200 }
        else if lower.contains(q) { score += 120 }
        else {
            guard let gaps = subsequenceGaps(q, in: lower) else { return nil }
            score += max(10, 80 - gaps)
        }
        return score - lower.count / 8                       // a igualdade, o caminho mais curto ganha
    }

    /// Soma dos saltos entre as letras da busca dentro do texto; nil se alguma letra não aparece em ordem.
    private static func subsequenceGaps(_ q: String, in text: String) -> Int? {
        var idx = text.startIndex, gaps = 0, last: String.Index?
        for ch in q {
            guard let found = text[idx...].firstIndex(of: ch) else { return nil }
            if let l = last { gaps += text.distance(from: l, to: found) - 1 }
            last = found; idx = text.index(after: found)
        }
        return gaps
    }
}

struct FileListing: Equatable {
    var paths: [String]
    var truncated: Bool
}

enum ProjectFiles {
    static let skippedFolders: Set<String> = [".git", ".build", "node_modules", "DerivedData", "Pods", ".venv", "__pycache__", ".gradle"]

    /// Os arquivos do projeto: em repositório, os rastreados mais os novos que não estão no .gitignore; fora dele, uma varredura que pula as pastas geradas.
    /// Mexe em processo e disco: chamar fora da thread principal.
    nonisolated static func list(root: String) -> FileListing {
        if let r = GitProcess.run(repo: root, ["ls-files", "-z", "--cached", "--others", "--exclude-standard"], timeout: 10), r.status == 0 || r.truncated {
            var raw = r.stdout.split(separator: 0).compactMap { String(data: Data($0), encoding: .utf8) }
            // Os ignorados também aparecem (.env, logs, dist…): a árvore diz o que existe, não o que o git versiona. As pastas ignoradas vêm
            // numa entrada só ("dist/"); entra-se nelas, menos nas de dependências e do próprio git (skippedFolders).
            if let ig = GitProcess.run(repo: root, ["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"], timeout: 10), ig.status == 0 || ig.truncated {
                for entry in ig.stdout.split(separator: 0).compactMap({ String(data: Data($0), encoding: .utf8) }) {
                    if entry.hasSuffix("/") { raw += walk(root: root, under: String(entry.dropLast())).paths }
                    else if (entry as NSString).lastPathComponent != ".DS_Store" { raw.append(entry) }
                }
            }
            return cap(Array(Set(raw)).sorted(), extra: r.truncated)
        }
        return walk(root: root)
    }

    private static func cap(_ paths: [String], extra: Bool) -> FileListing {
        paths.count > FileLimits.maxTreeEntries ? FileListing(paths: Array(paths.prefix(FileLimits.maxTreeEntries)), truncated: true) : FileListing(paths: paths, truncated: extra)
    }

    /// Varre `root` (ou só a subpasta `under`, devolvendo os caminhos a partir de `root`), pulando as pastas de `skippedFolders`.
    nonisolated static func walk(root: String, under sub: String = "") -> FileListing {
        let base = sub.isEmpty ? root : (root as NSString).appendingPathComponent(sub)
        if skippedFolders.contains((sub as NSString).lastPathComponent) { return FileListing(paths: [], truncated: false) }
        guard let e = FileManager.default.enumerator(atPath: base) else { return FileListing(paths: [], truncated: false) }
        var out: [String] = [], truncated = false
        while let rel = e.nextObject() as? String {
            let name = (rel as NSString).lastPathComponent
            let type = e.fileAttributes?[.type] as? FileAttributeType
            if type == .typeSymbolicLink { e.skipDescendants() }          // links são listados como arquivos; nunca se entra neles
            else if type == .typeDirectory {
                if skippedFolders.contains(name) { e.skipDescendants() }
                continue
            }
            if name == ".DS_Store" { continue }
            out.append(sub.isEmpty ? rel : sub + "/" + rel)
            if out.count >= FileLimits.maxTreeEntries { truncated = true; break }
        }
        return FileListing(paths: out.sorted(), truncated: truncated)
    }
}

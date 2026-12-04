import Foundation

/// Uma pasta que o usuário adicionou ao notch (um repositório ou qualquer pasta).
struct Project: Identifiable, Equatable {
    var path: String
    var branch: String? = nil      // só se a pasta é um repositório git
    var exists = true
    var isGroup = false            // pasta-mãe: ao clicar, mostra as pastas de dentro
    var children: [Project] = []   // as pastas de dentro (um nível só), preenchidas em segundo plano
    var remoteRepo: String? = nil  // nome do repositório no servidor (Azure DevOps ou GitHub), lido do `origin` em .git/config

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    /// Para a linha da lista quando não há branch (pasta sem .git): onde a pasta está, com ~.
    var shortPath: String { ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }

    /// Lê o estado de uma pasta (existe? qual a branch?). Mexe em disco: chamar fora da thread principal.
    nonisolated static func load(_ path: String, isGroup: Bool = false, fm: FileManager = .default) -> Project {
        let url = URL(fileURLWithPath: path)
        var p = Project(path: path, branch: GitBranch.read(repo: url, fm: fm), exists: fm.fileExists(atPath: path), isGroup: isGroup)
        p.remoteRepo = GitRemote.repoName(of: url, fm: fm)
        if isGroup { p.children = ProjectKind.subfolders(of: path, fm: fm).map { load($0, fm: fm) } }
        return p
    }
}

enum ProjectKind {
    static let maxChildren = 100

    /// As pastas visíveis de dentro de uma pasta (um nível só), em ordem alfabética.
    nonisolated static func subfolders(of path: String, fm: FileManager = .default) -> [String] {
        let url = URL(fileURLWithPath: path)
        let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.path).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.prefix(maxChildren).map { $0 }
    }

    /// Sugestão ao adicionar: com .git é projeto; sem .git mas com repositórios dentro é grupo.
    nonisolated static func suggestsGroup(_ path: String, fm: FileManager = .default) -> Bool {
        if GitBranch.gitDirectory(of: URL(fileURLWithPath: path), fm: fm) != nil { return false }
        return subfolders(of: path, fm: fm).contains { GitBranch.gitDirectory(of: URL(fileURLWithPath: $0), fm: fm) != nil }
    }
}

/// Lê a branch direto dos arquivos do git, sem rodar o comando `git` (é instantâneo e não trava nada).
enum GitBranch {
    static func read(repo: URL, fm: FileManager = .default) -> String? {
        guard let gitDir = gitDirectory(of: repo, fm: fm),
              let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
        else { return nil }
        let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref:") {
            let ref = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
            return ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
        }
        return line.isEmpty ? nil : String(line.prefix(7))       // HEAD solto: o começo do commit
    }

    /// `.git` pode ser uma pasta, ou um arquivo "gitdir: caminho" (worktrees e submódulos).
    static func gitDirectory(of repo: URL, fm: FileManager = .default) -> URL? {
        let dotGit = repo.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dotGit.path, isDirectory: &isDir) else { return nil }
        if isDir.boolValue { return dotGit }
        guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
              let line = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
        let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: path, relativeTo: repo).standardizedFileURL
    }
}


/// O repositório no servidor, lido do `origin` da pasta (sem rodar o git). Serve para ligar uma pasta aos PRs dela no Azure DevOps.
enum GitRemote {
    struct Parsed: Equatable { let host: String; let org: String?; let project: String?; let repo: String }

    /// Reconhece os endereços comuns do Azure DevOps e do GitHub (https e ssh).
    static func parse(_ raw: String) -> Parsed? {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func decoded(_ s: String) -> String { s.removingPercentEncoding ?? s }
        func stripGit(_ s: String) -> String { s.hasSuffix(".git") ? String(s.dropLast(4)) : s }
        // git@ssh.dev.azure.com:v3/org/Projeto/Repo   |   git@github.com:dono/repo.git
        if let at = url.firstIndex(of: "@"), !url.contains("://"), let colon = url[at...].firstIndex(of: ":") {
            let host = String(url[url.index(after: at)..<colon]), path = url[url.index(after: colon)...].split(separator: "/").map(String.init)
            if host == "ssh.dev.azure.com" || host == "vs-ssh.visualstudio.com", path.count == 4, path[0] == "v3" { return Parsed(host: "dev.azure.com", org: decoded(path[1]), project: decoded(path[2]), repo: decoded(stripGit(path[3]))) }
            if host == "github.com", path.count == 2 { return Parsed(host: host, org: path[0], project: nil, repo: stripGit(path[1])) }
            return nil
        }
        guard let u = URL(string: url), let host = u.host else { return nil }
        let parts = u.path.split(separator: "/").map { decoded(String($0)) }
        if host == "dev.azure.com", parts.count >= 4, parts[2] == "_git" { return Parsed(host: host, org: parts[0], project: parts[1], repo: stripGit(parts[3])) }
        if host.hasSuffix(".visualstudio.com"), parts.count >= 3, let g = parts.firstIndex(of: "_git"), g + 1 < parts.count {
            return Parsed(host: "dev.azure.com", org: String(host.dropLast(".visualstudio.com".count)), project: g >= 1 ? parts[g - 1] : nil, repo: stripGit(parts[g + 1]))
        }
        if host == "github.com", parts.count >= 2 { return Parsed(host: host, org: parts[0], project: nil, repo: stripGit(parts[1])) }
        return nil
    }

    /// O `url` do `origin` (ou do primeiro remoto) num texto de `.git/config`.
    static func originURL(in config: String) -> String? {
        var current: String?, first: String?, origin: String?
        for raw in config.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { current = line.hasPrefix("[remote ") ? line : nil; continue }
            guard let section = current, line.hasPrefix("url"), let eq = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if first == nil { first = value }
            if section.contains("\"origin\"") { origin = value }
        }
        return origin ?? first
    }

    /// Lê o `config` da pasta (também de worktrees, que guardam o config no repositório comum).
    static func repoName(of folder: URL, fm: FileManager = .default) -> String? {
        guard var gitDir = GitBranch.gitDirectory(of: folder, fm: fm) else { return nil }
        if let common = try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8) {
            let rel = common.trimmingCharacters(in: .whitespacesAndNewlines)
            gitDir = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : URL(fileURLWithPath: rel, relativeTo: gitDir).standardizedFileURL
        }
        guard let config = try? String(contentsOf: gitDir.appendingPathComponent("config"), encoding: .utf8), let url = originURL(in: config) else { return nil }
        return parse(url)?.repo
    }
}

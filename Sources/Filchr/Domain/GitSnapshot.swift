import Foundation

/// Uma mudança entre dois retratos do projeto (por exemplo: o início da sessão e agora).
struct SessionChange: Equatable {
    let path: String
    let status: Character          // A novo, M modificado, D apagado
    let added: Int?
    let removed: Int?              // os dois nil = binário

    var row: DiffPresentation.Row { DiffPresentation.Row(code: String(status), path: path, added: added, removed: removed, isBinary: added == nil) }
}

/// Retratos do projeto: uma árvore do git do que está na pasta num instante (arquivos rastreados e novos, sem os ignorados), para comparar com outro
/// instante. É assim que se sabe o que mudou DESDE O INÍCIO DE UMA SESSÃO, mesmo que o Claude tenha feito commits no meio.
///
/// Nada é gravado no repositório do usuário: os objetos novos vão para um diretório do Filchr (`GIT_OBJECT_DIRECTORY`), lendo os do repositório como
/// alternativa, e o índice é um arquivo temporário. Os retratos comparam bytes crus (`hardenAttributes`): não rodam filtros do repositório e dão o
/// mesmo resultado nas duas pontas, então não aparece mudança falsa por conversão de fim de linha.
enum GitSnapshot {
    static let maxPaths = 5_000                 // mais que isso de arquivos mudados e o retrato não vale (ruído demais)
    static let maxFileBytes = 50_000_000        // arquivos maiores não entram no retrato (ficam como no último commit)

    /// Onde ficam os retratos de todas as sessões (fora do repositório). Cada sessão tem a sua pasta de objetos, apagada inteira quando ela expira.
    nonisolated(unsafe) static var snapshotsRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".filchr/snapshots")

    /// Só letras, números, - e _ : o id da sessão vira nome de pasta.
    nonisolated static func directoryName(for sessionID: String) -> String {
        String(sessionID.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
    }
    /// A pasta de objetos de uma sessão.
    nonisolated static func objects(for sessionID: String, root: URL = snapshotsRoot) -> URL {
        root.appendingPathComponent(directoryName(for: sessionID)).appendingPathComponent("objects")
    }

    /// A raiz do repositório que contém `dir`. nil = não é repositório.
    nonisolated static func root(of dir: String) -> String? {
        guard let r = GitProcess.run(repo: dir, ["rev-parse", "--show-toplevel"], timeout: 3), r.status == 0 else { return nil }
        let s = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// As variáveis que fazem o git gravar objetos no diretório do Filchr e ler os do repositório.
    nonisolated private static func environment(root: String, objects: URL, index: URL? = nil) -> [String: String]? {
        guard let r = GitProcess.run(repo: root, ["rev-parse", "--path-format=absolute", "--git-path", "objects"], timeout: 3), r.status == 0 else { return nil }
        let repoObjects = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        try? FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
        var env = ["GIT_OBJECT_DIRECTORY": objects.path, "GIT_ALTERNATE_OBJECT_DIRECTORIES": repoObjects]
        if let index { env["GIT_INDEX_FILE"] = index.path }
        return env
    }

    // MARK: capturar

    /// Tira o retrato do projeto agora e devolve o id da árvore. Mexe em processo e disco: chamar fora da thread principal. nil = não é repositório,
    /// o git falhou ou há mudanças demais.
    nonisolated static func capture(repo dir: String, objects: URL) -> String? {
        guard let root = root(of: dir) else { return nil }
        let index = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        guard let env = environment(root: root, objects: objects, index: index) else { return nil }
        func git(_ args: [String], input: Data? = nil) -> GitProcess.Output? {
            GitProcess.run(repo: root, args, timeout: 30, maxBytes: 16_000_000, env: env, input: input, hardenAttributes: true)
        }

        // 1. O índice temporário começa no último commit (os arquivos que não mudaram já estão nos objetos do repositório).
        guard git(["read-tree", GitDiffReader.baseRevision(repo: root)])?.status == 0 else { return nil }

        // 2. O que mudou na pasta desde o commit: modificados, novos e apagados. O status lê o índice de verdade, sem gravar nele.
        guard let st = GitProcess.run(repo: root, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames"], timeout: 30, maxBytes: 16_000_000, hardenAttributes: true),
              st.status == 0, !st.truncated else { return nil }
        var files: [(path: String, executable: Bool)] = [], links: [String] = [], deleted: [String] = []
        for record in String(decoding: st.stdout, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: true) where record.count > 3 {
            let path = GitPath.unquote(String(record.dropFirst(3)))
            guard !path.contains("\n") else { continue }          // a lista do hash-object é uma por linha
            let full = (root as NSString).appendingPathComponent(path)
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: full) else { deleted.append(path); continue }          // sumiu
            switch attrs[.type] as? FileAttributeType {
            case .typeRegular:
                if let size = (attrs[.size] as? NSNumber)?.intValue, size > maxFileBytes { continue }
                files.append((path, ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o111 != 0))
            case .typeSymbolicLink: links.append(path)
            default: continue          // pasta (submódulo), socket…: fica como no último commit
            }
        }
        guard files.count + links.count + deleted.count <= maxPaths else { return nil }

        // 3. O conteúdo cru desses arquivos vira objetos (sem filtros), no diretório do Filchr.
        var info = Data()
        if !files.isEmpty {
            guard let h = git(["hash-object", "-w", "--no-filters", "--stdin-paths"], input: Data((files.map(\.path).joined(separator: "\n") + "\n").utf8)), h.status == 0 else { return nil }
            let shas = String(decoding: h.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
            guard shas.count == files.count else { return nil }
            for (f, sha) in zip(files, shas) { info.append(Data("\(f.executable ? "100755" : "100644") \(sha)\t\(f.path)\0".utf8)) }
        }
        for path in links {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: (root as NSString).appendingPathComponent(path)),
                  let h = git(["hash-object", "-w", "--no-filters", "--stdin"], input: Data(target.utf8)), h.status == 0 else { continue }
            info.append(Data("120000 \(String(decoding: h.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))\t\(path)\0".utf8))
        }
        for path in deleted { info.append(Data("0 \(String(repeating: "0", count: 40))\t\(path)\0".utf8)) }
        if !info.isEmpty { guard git(["update-index", "-z", "--add", "--index-info"], input: info)?.status == 0 else { return nil } }

        // 4. A árvore do índice temporário é o retrato.
        guard let w = git(["write-tree"]), w.status == 0 else { return nil }
        let tree = String(decoding: w.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return tree.count == 40 ? tree : nil
    }

    // MARK: comparar

    /// O que mudou entre dois retratos, por caminho. nil = o git falhou. Só lê.
    nonisolated static func changes(repo dir: String, from: String, to: String, objects: URL) -> [SessionChange]? {
        if from == to { return [] }
        guard let root = root(of: dir), let env = environment(root: root, objects: objects) else { return nil }
        func tree(_ flag: String) -> GitProcess.Output? {
            GitProcess.run(repo: root, ["diff-tree", "-r", "--no-renames", flag, "-z", from, to], timeout: 15, maxBytes: 16_000_000, env: env, hardenAttributes: true)
        }
        guard let n = tree("--numstat"), n.status == 0, !n.truncated, let s = tree("--name-status"), s.status == 0, !s.truncated else { return nil }
        let stats = GitNumstatParser.parse(String(decoding: n.stdout, as: UTF8.self))
        let letters = GitNameStatusParser.parse(String(decoding: s.stdout, as: UTF8.self))
        return letters.map { path, letter in SessionChange(path: path, status: letter, added: stats[path]?.added, removed: stats[path]?.removed) }
            .sorted { $0.path < $1.path }
    }

    /// O diff de um arquivo entre dois retratos.
    nonisolated static func diff(repo dir: String, from: String, to: String, path: String, objects: URL) -> GitDiffResult {
        guard let root = root(of: dir), let env = environment(root: root, objects: objects) else { return .failed("não foi possível abrir o repositório") }
        guard let r = GitProcess.run(repo: root, ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames", from, to, "--", path], env: env, hardenAttributes: true) else {
            return .failed("o git demorou demais ou não pôde rodar")
        }
        if r.truncated { return .tooLarge }
        guard r.status == 0 else { return .failed(GitDiffReader.firstLine(r.stderr)) }
        return .ready(GitDiffParser.parse(String(decoding: r.stdout, as: UTF8.self)).first ?? FileDiff(path: path))
    }
}

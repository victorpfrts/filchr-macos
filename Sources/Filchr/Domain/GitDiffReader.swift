import Foundation

/// Roda o `git` numa pasta, sem tocar no lock do repositório. Mexe em processo e disco: chamar fora da thread principal.
enum GitProcess {
    struct Output {
        let status: Int32
        let stdout: Data
        let stderr: String
        let truncated: Bool          // a saída passou de `maxBytes` e o processo foi encerrado
    }

    /// Escrever num pipe cujo processo já saiu não pode derrubar o app (SIGPIPE).
    private static let ignoreBrokenPipes: Void = { signal(SIGPIPE, SIG_IGN) }()

    /// Guarda o que a leitura do stderr (em outra fila) encontrou.
    private final class Box: @unchecked Sendable { var data = Data() }

    /// nil = o git não pôde rodar ou demorou mais que `timeout`.
    /// - env: variáveis a mais (os retratos usam `GIT_INDEX_FILE` e o diretório de objetos próprio).
    /// - input: o que vai para a entrada padrão (por exemplo a lista de arquivos do `hash-object --stdin-paths`).
    /// - hardenAttributes: lê os atributos de uma árvore vazia em vez do `.gitattributes` do repositório. Isso impede que o git rode os filtros de limpeza
    ///   (`filter.<nome>.clean`) que a configuração do repositório define; o preço é comparar o conteúdo cru, sem conversão de fim de linha.
    nonisolated static func run(repo: String, _ args: [String], timeout: TimeInterval = 8, maxBytes: Int = DiffLimits.maxOutputBytes,
                                env: [String: String] = [:], input: Data? = nil, hardenAttributes: Bool = false) -> Output? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // Abrir um repositório de terceiros não pode executar nada que esteja na configuração dele: sem fsmonitor (um programa que o git roda no status
        // e no diff) e, nos diffs, sem textconv nem diff externo (ver `GitDiffReader`). Todo `git` do Filchr passa por aqui.
        p.arguments = ["-C", repo, "--literal-pathspecs", "-c", "core.quotepath=false", "-c", "core.fsmonitor=false"] + args
        var environment = ["GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C", "GIT_PAGER": "cat"].merging(env) { _, new in new }
        if hardenAttributes { environment["GIT_ATTR_SOURCE"] = GitDiffReader.emptyTree }
        p.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        _ = Self.ignoreBrokenPipes
        let out = Pipe(), err = Pipe(), inPipe = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = input == nil ? FileHandle.nullDevice : inPipe
        // `waitUntilExit` confere o término em ciclos de ~50 ms: cada chamada ao git custava ~55 ms a mais do que o próprio git. O semáforo acorda na hora.
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return nil }
        if let input {          // numa fila à parte: uma lista grande não pode travar enquanto o git escreve a saída
            DispatchQueue.global().async { try? inPipe.fileHandleForWriting.write(contentsOf: input); try? inPipe.fileHandleForWriting.close() }
        }
        let errBox = Box(), group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errBox.data = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let timedOut = Box()
        let killer = DispatchWorkItem { if p.isRunning { timedOut.data = Data([1]); p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        var data = Data(), truncated = false
        while true {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            if data.count + chunk.count > maxBytes { truncated = true; p.terminate(); break }
            data.append(chunk)
        }
        exited.wait(); killer.cancel(); group.wait()
        if !timedOut.data.isEmpty { return nil }
        return Output(status: p.terminationStatus, stdout: data, stderr: String(decoding: errBox.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), truncated: truncated)
    }
}

/// O que a leitura do diff de um arquivo devolveu. Cada caso vira uma tela própria (ADR 2026-10-07, estados especiais).
enum GitDiffResult: Equatable {
    case ready(FileDiff)
    case tooLarge                 // a saída do git passou do limite de leitura
    case folder(files: Int, more: Bool)      // pasta nova inteira fora do git: quantos arquivos há dentro (more: a contagem foi cortada)
    case failed(String)           // primeira linha do erro do git (ou o motivo)
}

enum GitDiffReader {
    /// A árvore vazia do git: base de comparação num repositório sem nenhum commit.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    /// `HEAD`, ou a árvore vazia quando ainda não há commit.
    nonisolated static func baseRevision(repo: String) -> String {
        GitProcess.run(repo: repo, ["rev-parse", "--verify", "-q", "HEAD"], timeout: 3)?.status == 0 ? "HEAD" : emptyTree
    }

    /// +/− de cada arquivo rastreado (staged e não staged juntos). nil = não foi possível ler. Arquivos fora do git não aparecem aqui.
    nonisolated static func stats(repo: String) -> [String: FileStat]? {
        let base = baseRevision(repo: repo)
        guard let r = GitProcess.run(repo: repo, ["diff", base, "--numstat", "-z", "--no-renames", "--no-ext-diff", "--no-textconv"]), r.status == 0, !r.truncated else { return nil }
        return GitNumstatParser.parse(String(decoding: r.stdout, as: UTF8.self))
    }

    /// O diff de um arquivo contra o último commit. `untracked`: arquivo novo fora do git, mostrado inteiro como adição.
    nonisolated static func diff(repo: String, path: String, untracked: Bool) -> GitDiffResult {
        if path.hasSuffix("/") { return folder(repo: repo, path: path) }          // o git lista uma pasta nova inteira como "dir/"
        let args: [String]
        if untracked {
            args = ["diff", "--no-index", "--no-color", "--no-ext-diff", "--no-textconv", "--", "/dev/null", path]
        } else {
            args = ["diff", baseRevision(repo: repo), "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames", "--", path]
        }
        guard let r = GitProcess.run(repo: repo, args) else { return .failed("o git demorou demais ou não pôde rodar") }
        if r.truncated { return .tooLarge }
        // `--no-index` sai com 1 quando há diferença; o resto só vale com 0.
        guard r.status == 0 || (untracked && r.status == 1) else { return .failed(firstLine(r.stderr)) }
        let text = String(decoding: r.stdout, as: UTF8.self)
        let file = GitDiffParser.parse(text).first ?? FileDiff(path: path)
        return .ready(file)
    }

    /// Os arquivos novos dentro de uma pasta que o git ainda não conhece (respeitando o .gitignore).
    nonisolated private static func folder(repo: String, path: String) -> GitDiffResult {
        guard let r = GitProcess.run(repo: repo, ["ls-files", "--others", "--exclude-standard", "-z", "--", path], maxBytes: 200_000) else { return .failed("o git demorou demais ou não pôde rodar") }
        guard r.status == 0 || r.truncated else { return .failed(firstLine(r.stderr)) }
        let count = r.stdout.split(separator: 0).count
        return .folder(files: count, more: r.truncated)
    }

    static func firstLine(_ s: String) -> String { s.split(separator: "\n").first.map(String.init) ?? "erro desconhecido do git" }
}

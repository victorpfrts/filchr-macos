import Foundation

/// Qual arquivo de qual repositório tem o diff aberto.
struct DiffTarget: Equatable {
    let repo: String
    let path: String
    let untracked: Bool          // arquivo novo fora do git: mostrado inteiro como adição
    /// Com isto, o diff é entre dois retratos do projeto (o início de uma sessão e um instante depois), e não contra o último commit.
    var range: SnapshotRange? = nil
}

struct SnapshotRange: Equatable {
    let from: String
    let to: String
    let objects: String          // a pasta de objetos da sessão (onde estão os dois retratos)
}

/// O que a tela de Mudanças mostra: o +/− de cada arquivo (por repositório) e o diff do arquivo aberto. Só leitura.
/// A leitura roda fora da thread principal; uma leitura que chega depois de outra mais nova é descartada.
@MainActor
final class ChangesStore: ObservableObject {
    enum DiffState: Equatable { case idle, loading, ready(FileDiff), tooLarge, folder(files: Int, more: Bool), failed(String) }

    @Published private(set) var stats: [String: [String: FileStat]] = [:]
    @Published private(set) var diff: DiffState = .idle
    private(set) var target: DiffTarget?

    private let statsReader: @Sendable (String) -> [String: FileStat]?
    private let diffReader: @Sendable (DiffTarget) -> GitDiffResult
    private var diffGeneration = 0
    private var statsGeneration: [String: Int] = [:]

    init(statsReader: @escaping @Sendable (String) -> [String: FileStat]? = { GitDiffReader.stats(repo: $0) },
         diffReader: @escaping @Sendable (DiffTarget) -> GitDiffResult = { t in
             if let r = t.range { return GitSnapshot.diff(repo: t.repo, from: r.from, to: r.to, path: t.path, objects: URL(fileURLWithPath: r.objects)) }
             return GitDiffReader.diff(repo: t.repo, path: t.path, untracked: t.untracked)
         }) {
        self.statsReader = statsReader; self.diffReader = diffReader
    }

    /// Relê o +/− dos arquivos do repositório. Se falhar, mantém o último retrato bom.
    func loadStats(repo: String) {
        let mine = (statsGeneration[repo] ?? 0) + 1
        statsGeneration[repo] = mine
        let read = statsReader
        Task { [weak self] in
            let result = await Task.detached { read(repo) }.value
            guard let self, self.statsGeneration[repo] == mine, let result else { return }
            self.stats[repo] = result
        }
    }

    func openDiff(_ t: DiffTarget) {
        diffGeneration += 1
        let mine = diffGeneration
        target = t; diff = .loading
        let read = diffReader
        Task { [weak self] in
            let result = await Task.detached { read(t) }.value
            guard let self, self.diffGeneration == mine else { return }
            self.diff = Self.state(result)
        }
    }

    private static func state(_ r: GitDiffResult) -> DiffState {
        switch r {
        case .ready(let f): return .ready(f)
        case .tooLarge: return .tooLarge
        case .folder(let n, let more): return .folder(files: n, more: more)
        case .failed(let why): return .failed(why)
        }
    }

    /// Relê o diff aberto (por exemplo depois que o arquivo mudou no disco), sem piscar "carregando".
    func reloadDiff() {
        guard let t = target else { return }
        diffGeneration += 1
        let mine = diffGeneration
        let read = diffReader
        Task { [weak self] in
            let result = await Task.detached { read(t) }.value
            guard let self, self.diffGeneration == mine else { return }
            self.diff = Self.state(result)
        }
    }

    func closeDiff() { diffGeneration += 1; target = nil; diff = .idle }
}

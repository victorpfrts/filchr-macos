import Foundation

/// As listas de arquivos dos projetos (lidas em segundo plano) e a árvore achatada que a tela mostra. Só leitura.
@MainActor
final class ProjectFilesStore: ObservableObject {
    @Published private(set) var listings: [String: FileListing] = [:]
    private var generation: [String: Int] = [:]
    private let lister: @Sendable (String) -> FileListing

    private struct CacheKey: Equatable { let root: String; let version: Int; let expanded: Set<String>; let changed: Set<String>; let details: [String: DiffPresentation.Row]; let only: Bool }
    private var versions: [String: Int] = [:]
    private var cache: [String: (key: CacheKey, rows: [FileTreeRow])] = [:]

    init(lister: @escaping @Sendable (String) -> FileListing = { ProjectFiles.list(root: $0) }) { self.lister = lister }

    /// (Re)lê a lista de arquivos do projeto. Uma leitura velha que chega depois de uma nova é descartada.
    func load(root: String) {
        let mine = (generation[root] ?? 0) + 1
        generation[root] = mine
        let list = lister
        Task { [weak self] in
            let result = await Task.detached { list(root) }.value
            guard let self, self.generation[root] == mine else { return }
            if self.listings[root] != result { self.versions[root, default: 0] += 1; self.listings[root] = result }
        }
    }

    func paths(root: String) -> [String] { listings[root]?.paths ?? [] }

    /// A árvore do projeto, com as pastas abertas em `expanded` (caminhos relativos). Guarda o último resultado para não refazer a árvore a cada desenho.
    func rows(root: String, expanded: Set<String>, changed: Set<String>, details: [String: DiffPresentation.Row] = [:], onlyChanges: Bool = false) -> [FileTreeRow] {
        guard let l = listings[root] else { return [] }
        let key = CacheKey(root: root, version: versions[root] ?? 0, expanded: expanded, changed: changed, details: details, only: onlyChanges)
        if let hit = cache[root], hit.key == key { return hit.rows }
        let rows = FileTree.rows(paths: l.paths, expanded: expanded, changed: changed, details: details, onlyChanges: onlyChanges)
        cache[root] = (key, rows)
        return rows
    }
}

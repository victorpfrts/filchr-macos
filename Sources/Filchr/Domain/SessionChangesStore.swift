import Foundation

/// O retrato do projeto no início de uma sessão (ou no momento em que o Filchr a viu pela primeira vez).
struct SessionBaseline: Codable, Equatable {
    let sessionID: String
    let repo: String            // a raiz do repositório
    let tree: String            // o id da árvore do retrato (ver GitSnapshot)
    let createdAt: Date
}

/// O que mudou numa sessão: do retrato do início ao retrato de um instante depois.
struct SessionChangeSet: Equatable {
    let sessionID: String
    let repo: String
    let from: String
    let to: String
    let changes: [SessionChange]
    let capturedAt: Date

    var rows: [DiffPresentation.Row] { changes.map(\.row) }
}

/// "O que o Claude mudou nesta sessão": guarda o retrato do início de cada sessão e calcula, sob demanda, o que mudou desde então.
/// Só lê o repositório; os objetos dos retratos ficam no diretório do Filchr (ver `GitSnapshot`).
@MainActor
final class SessionChangesStore: ObservableObject {
    @Published private(set) var baselines: [String: SessionBaseline] = [:]
    @Published private(set) var results: [String: SessionChangeSet] = [:]

    /// Retratos mais velhos que isto saem da lista (a sessão já foi esquecida).
    static let keepDays = 14
    static let minRefreshInterval: TimeInterval = 5

    private let capture: @Sendable (_ dir: String, _ objects: URL) -> (repo: String, tree: String)?
    private let compare: @Sendable (_ repo: String, _ from: String, _ to: String, _ objects: URL) -> [SessionChange]?
    private let storeURL: URL?
    let root: URL                          // onde ficam as pastas de objetos (uma por sessão)
    private let now: () -> Date
    private var pendingCapture = Set<String>(), failed = Set<String>(), refreshing = Set<String>()
    private var lastRefresh: [String: Date] = [:], lastStatus: [String: AgentStatus] = [:]

    /// `storeURL` nil: não guarda em disco (testes). `capture` recebe uma pasta e devolve a raiz do repositório e a árvore do retrato.
    init(storeURL: URL? = SessionChangesStore.defaultStoreURL,
         root: URL = GitSnapshot.snapshotsRoot,
         capture: @escaping @Sendable (String, URL) -> (repo: String, tree: String)? = { dir, objects in
             guard let repo = GitSnapshot.root(of: dir), let tree = GitSnapshot.capture(repo: repo, objects: objects) else { return nil }
             return (repo, tree)
         },
         compare: @escaping @Sendable (String, String, String, URL) -> [SessionChange]? = { GitSnapshot.changes(repo: $0, from: $1, to: $2, objects: $3) },
         now: @escaping () -> Date = { Date() }) {
        self.storeURL = storeURL; self.root = root; self.capture = capture; self.compare = compare; self.now = now
        load()
    }

    /// A pasta de objetos desta sessão (onde estão o retrato do início e os de depois).
    func objectsURL(for sessionID: String) -> URL { GitSnapshot.objects(for: sessionID, root: root) }

    nonisolated static var defaultStoreURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".filchr/session-baselines.json") }

    // MARK: sessões

    /// Chamado a cada mudança da lista de sessões: uma sessão nova ganha o retrato do início, e uma que acabou de concluir atualiza o que mudou.
    func observe(_ sessions: [AgentSession]) {
        for s in sessions {
            if let before = lastStatus[s.id], before != s.status, s.status == .done, baselines[s.id] != nil { refresh(sessionID: s.id, force: true) }
            lastStatus[s.id] = s.status
            guard baselines[s.id] == nil, !pendingCapture.contains(s.id), !failed.contains(s.id), !s.cwd.isEmpty else { continue }
            pendingCapture.insert(s.id)
            let id = s.id, cwd = s.cwd, read = capture, objects = objectsURL(for: s.id)
            Task { [weak self] in
                let r = await Task.detached { read(cwd, objects) }.value
                guard let self else { return }
                self.pendingCapture.remove(id)
                guard let r else { self.failed.insert(id); return }          // pasta sem git: não tenta de novo
                self.baselines[id] = SessionBaseline(sessionID: id, repo: r.repo, tree: r.tree, createdAt: self.now())
                self.save()
            }
        }
    }

    /// O caminho real (atalhos resolvidos): o git devolve `/private/var/...` para uma pasta registrada como `/var/...`, e os dois precisam bater.
    nonisolated static func canonical(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path }
    private var canonicalCache: [String: String] = [:]
    func canonicalPath(_ path: String) -> String {
        if let c = canonicalCache[path] { return c }
        let c = Self.canonical(path); canonicalCache[path] = c; return c
    }

    /// A sessão mais recente (com retrato) de um repositório: é a que a coluna do projeto mostra.
    func latest(inRepo repo: String, among sessions: [AgentSession]) -> (session: AgentSession, baseline: SessionBaseline)? {
        let wanted = canonicalPath(repo)
        return sessions.filter { s in baselines[s.id].map { canonicalPath($0.repo) == wanted } ?? false }
            .max { $0.updatedAt < $1.updatedAt }.flatMap { s in baselines[s.id].map { (s, $0) } }
    }

    // MARK: o que mudou

    /// Tira o retrato de agora e compara com o do início. Com limite de frequência (a lista é atualizada de tempos em tempos).
    func refresh(sessionID: String, force: Bool = false) {
        guard let b = baselines[sessionID], !refreshing.contains(sessionID) else { return }
        if !force, let last = lastRefresh[sessionID], now().timeIntervalSince(last) < Self.minRefreshInterval { return }
        refreshing.insert(sessionID); lastRefresh[sessionID] = now()
        let read = capture, diff = compare, objects = objectsURL(for: sessionID)
        Task { [weak self] in
            let result: (to: String, changes: [SessionChange])? = await Task.detached {
                guard let current = read(b.repo, objects), let changes = diff(b.repo, b.tree, current.tree, objects) else { return nil }
                return (current.tree, changes)
            }.value
            guard let self else { return }
            self.refreshing.remove(sessionID)
            guard let result else { return }          // falhou: fica o último resultado bom
            self.results[sessionID] = SessionChangeSet(sessionID: sessionID, repo: b.repo, from: b.tree, to: result.to, changes: result.changes, capturedAt: self.now())
        }
    }

    // MARK: disco

    /// O que fazer com as pastas de objetos: apagar as que não têm mais retrato na lista (sessão esquecida) e, se o total passar do limite, as das sessões
    /// mais antigas (que também saem da lista). Pura: quem executa é `pruneDisk`.
    struct DiskPlan: Equatable { var deleteDirs: [String]; var dropBaselines: [String] }

    nonisolated static func diskPlan(dirs: [(name: String, bytes: Int)], baselines: [SessionBaseline], maxBytes: Int) -> DiskPlan {
        let known = Dictionary(uniqueKeysWithValues: baselines.map { (GitSnapshot.directoryName(for: $0.sessionID), $0) })
        var delete = dirs.filter { known[$0.name] == nil }.map(\.name)          // sem retrato na lista: órfã
        var total = dirs.filter { known[$0.name] != nil }.reduce(0) { $0 + $1.bytes }
        var drop: [String] = []
        let withDirs = dirs.filter { known[$0.name] != nil }.sorted { known[$0.name]!.createdAt < known[$1.name]!.createdAt }          // as mais antigas primeiro
        for d in withDirs where total > maxBytes {
            total -= d.bytes; delete.append(d.name); drop.append(known[d.name]!.sessionID)
        }
        return DiskPlan(deleteDirs: delete, dropBaselines: drop)
    }

    nonisolated static func directorySize(_ url: URL) -> Int {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total = 0
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += v?.fileSize ?? 0 }
        }
        return total
    }

    /// Limpa o disco dos retratos (chamado pelo app ao abrir; nunca sozinho, para um teste não apagar dados de verdade).
    func pruneDisk(maxBytes: Int = 1_000_000_000) {
        let root = root, current = Array(baselines.values)
        Task { [weak self] in
            let plan: DiskPlan = await Task.detached {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
                let dirs = names.map { (name: $0, bytes: Self.directorySize(root.appendingPathComponent($0))) }
                let plan = Self.diskPlan(dirs: dirs, baselines: current, maxBytes: maxBytes)
                for d in plan.deleteDirs { try? FileManager.default.removeItem(at: root.appendingPathComponent(d)) }
                return plan
            }.value
            guard let self, !plan.dropBaselines.isEmpty else { return }
            for id in plan.dropBaselines { self.baselines[id] = nil; self.results[id] = nil }
            self.save()
        }
    }

    private func load() {
        guard let url = storeURL, let data = try? Data(contentsOf: url), let list = try? JSONDecoder.iso.decode([SessionBaseline].self, from: data) else { return }
        let cutoff = now().addingTimeInterval(-Double(Self.keepDays) * 86_400)
        baselines = Dictionary(uniqueKeysWithValues: list.filter { $0.createdAt > cutoff }.map { ($0.sessionID, $0) })
    }

    private func save() {
        guard let url = storeURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let cutoff = now().addingTimeInterval(-Double(Self.keepDays) * 86_400)
        if let data = try? JSONEncoder.iso.encode(baselines.values.filter { $0.createdAt > cutoff }.sorted { $0.createdAt < $1.createdAt }) { try? data.write(to: url, options: .atomic) }
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
private extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

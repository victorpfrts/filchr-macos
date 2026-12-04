import Foundation

/// Busca na lista: cada palavra precisa aparecer no nome, na branch ou no caminho (sem diferenciar maiúsculas).
enum ProjectFilter {
    static func apply(_ projects: [Project], query: String) -> [Project] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return projects }
        func matches(_ p: Project) -> Bool {
            let hay = "\(p.name) \(p.branch ?? "") \(p.path)".lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        // Um grupo aparece se ele mesmo bate; senão, só se alguma pasta de dentro bate (e então só essas aparecem).
        return projects.compactMap { p in
            if !p.isGroup { return matches(p) ? p : nil }
            if matches(p) { return p }
            let hits = p.children.filter(matches)
            if hits.isEmpty { return nil }
            var g = p; g.children = hits; return g
        }
    }
}

/// Os projetos do notch: só as pastas que o usuário adicionou, na ordem dele. Nada é descoberto sozinho.
/// A lista mora nos Ajustes (por isso aparece lá também); o catálogo guarda o estado de cada pasta (existe? branch?),
/// lido fora da thread principal.
@MainActor
final class ProjectCatalog: ObservableObject {
    @Published private(set) var projects: [Project] = []
    /// O que mudou em cada repositório (por caminho). Lido em segundo plano, no máximo a cada `gitThrottle` segundos.
    @Published private(set) var gitStatus: [String: GitStatus] = [:]
    static let gitThrottle: TimeInterval = 15
    private var gitReadAt = Date.distantPast
    private var gitReading = false

    private let readList: () -> [String]
    private let writeList: ([String]) -> Void
    private let readGroups: () -> [String]
    private let writeGroups: ([String]) -> Void
    private let queue = DispatchQueue(label: "filchr.projects.read", qos: .utility)
    private var generation = 0

    init(list: @escaping () -> [String], setList: @escaping ([String]) -> Void,
         groups: @escaping () -> [String] = { [] }, setGroups: @escaping ([String]) -> Void = { _ in }) {
        readList = list; writeList = setList; readGroups = groups; writeGroups = setGroups
        projects = list().map { Project(path: $0, isGroup: groups().contains($0)) }          // já mostra os nomes; branch e existência chegam em refresh()
    }

    /// Relê o estado de cada pasta em segundo plano (a branch muda com um checkout; uma pasta pode ter sumido).
    func refresh() {
        generation += 1
        let mine = generation, paths = readList(), groups = Set(readGroups())
        queue.async { [weak self] in
            let items = paths.map { Project.load($0, isGroup: groups.contains($0)) }
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.generation == mine { self.projects = items; self.refreshGit() } } }
        }
    }

    /// Relê `git status` dos repositórios da lista (e de dentro dos grupos), em paralelo e fora da thread principal.
    /// Chamadas seguidas dentro do prazo são ignoradas, a não ser com `force`.
    func refreshGit(force: Bool = false, now: Date = .now) {
        guard !gitReading, force || now.timeIntervalSince(gitReadAt) >= Self.gitThrottle else { return }
        let repos = projects.flatMap { $0.isGroup ? $0.children : [$0] }.filter { $0.exists && $0.branch != nil }.map(\.path)
        guard !repos.isEmpty else { gitStatus = [:]; return }
        gitReading = true; gitReadAt = now
        queue.async { [weak self] in
            var found = [String: GitStatus](), lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: repos.count) { i in
                if let st = GitStatusReader.read(repo: repos[i]) { lock.lock(); found[repos[i]] = st; lock.unlock() }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.gitStatus = found; self?.gitReading = false } }
        }
    }

    /// Migração única: pastas já adicionadas, sem .git e com repositórios dentro, passam a ser grupos.
    /// Roda em segundo plano; quem já é grupo não muda e nada é desmarcado.
    func inferGroups(then done: @escaping () -> Void = {}) {
        let paths = readList(), known = Set(readGroups())
        queue.async { [weak self] in
            let found = paths.filter { !known.contains($0) && ProjectKind.suggestsGroup($0) }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if !found.isEmpty { self.writeGroups(self.readGroups() + found.filter { !self.readGroups().contains($0) }); self.commit(self.readList()) }
                done()
            } }
        }
    }

    func contains(_ path: String) -> Bool { readList().contains((path as NSString).standardizingPath) }

    /// Adiciona uma pasta no fim da lista (sem repetir), como projeto ou como grupo. Qualquer pasta serve, tenha .git ou não.
    func add(_ path: String, asGroup: Bool = false) {
        let clean = (path as NSString).standardizingPath
        var list = readList()
        if !list.contains(clean) { list.append(clean) }
        setKind(clean, asGroup)
        commit(list)
    }

    func add(_ paths: [String]) { paths.forEach { add($0, asGroup: false) } }

    /// Troca uma pasta já adicionada entre projeto e grupo.
    func setGroup(_ path: String, _ isGroup: Bool) { setKind(path, isGroup); commit(readList()) }

    private func setKind(_ path: String, _ isGroup: Bool) {
        var groups = readGroups().filter { $0 != path }
        if isGroup { groups.append(path) }
        writeGroups(groups)
    }

    /// Tira da lista do notch. Não mexe na pasta.
    func remove(_ path: String) { setKind(path, false); commit(readList().filter { $0 != path }) }

    func moveToTop(_ path: String) {
        var list = readList()
        guard let i = list.firstIndex(of: path), i > 0 else { return }
        list.remove(at: i); list.insert(path, at: 0)
        commit(list)
    }

    private func commit(_ list: [String]) {
        writeList(list)
        let known = Dictionary(projects.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let groups = Set(readGroups())
        projects = list.map { var p = known[$0] ?? Project(path: $0); p.isGroup = groups.contains($0); return p }
        refresh()
    }
}

/// Abre um projeto no terminal. Devolve o texto para a tela mostrar.
@MainActor
final class ProjectOpener {
    enum Mode { case shell, claude }
    private let launcher: TerminalLauncher
    private let channelBinary: () -> String?       // o app, se o Claude deve abrir com o canal do notch; nil = `claude` puro

    init(launcher: TerminalLauncher, channelBinary: @escaping () -> String? = { nil }) {
        self.launcher = launcher; self.channelBinary = channelBinary
    }

    /// Abre o Claude na pasta já com a primeira mensagem (o texto de uma nota).
    func openClaude(_ project: Project, prompt: String, fm: FileManager = .default) async -> (text: String, isError: Bool) {
        guard fm.fileExists(atPath: project.path) else { return ("a pasta de \(project.name) não existe mais", true) }
        switch await launcher.launch(path: project.path, mode: .claudePrompt(binary: channelBinary(), prompt: prompt)) {
        case .success: return ("Claude aberto em \(project.name) com a nota ✓", false)
        case .failure(.terminalNotInstalled): return ("o terminal escolhido não está instalado", true)
        case .failure(.cannotWriteScript): return ("não consegui preparar o terminal", true)
        case .failure(.openFailed): return ("o terminal não abriu: confira o terminal escolhido nos Ajustes", true)
        }
    }

    func open(_ project: Project, _ mode: Mode, fm: FileManager = .default) async -> (text: String, isError: Bool) {
        guard fm.fileExists(atPath: project.path) else { return ("a pasta de \(project.name) não existe mais", true) }
        let m: LaunchMode = mode == .claude ? (channelBinary().map { .claude(binary: $0) } ?? .claudePlain) : .shell
        switch await launcher.launch(path: project.path, mode: m) {
        case .success: return (mode == .claude ? "Claude aberto em \(project.name)" : "terminal aberto em \(project.name)", false)
        case .failure(.terminalNotInstalled): return ("o terminal escolhido não está instalado", true)
        case .failure(.cannotWriteScript): return ("não consegui preparar o terminal", true)
        case .failure(.openFailed): return ("o terminal não abriu: confira o terminal escolhido nos Ajustes", true)
        }
    }
}

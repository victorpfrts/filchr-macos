import Foundation

/// As pastas que o "Abrir" do notch em tela única oferece (ADR 2026-11-16, revisão): os projetos soltos e as pastas de dentro dos grupos.
/// Puro: a tela só pergunta "quais recentes" e "quais batem com o que foi digitado".
enum LaunchTargets {
    /// Todas as pastas que abrem um terminal: os projetos soltos, os grupos (a pasta-mãe, ex.: Acme) e as pastas de dentro deles,
    /// com ou sem git (a busca acha o que você procurar; a tela marca "sem git" e "grupo").
    static func flatten(_ projects: [Project]) -> [Project] {
        projects.flatMap { $0.isGroup ? [$0] + $0.children : [$0] }.filter(\.exists)
    }

    /// Os fixos, na ordem em que você os deixou; um fixo que sumiu dos projetos não aparece.
    static func pinned(_ all: [Project], paths: [String]) -> [Project] {
        let byPath = Dictionary(all.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return paths.compactMap { byPath[$0] }
    }

    /// As usadas mais recentemente (a última abertura de um terminal ou de um Claude pelo Filchr). Sem esse histórico, o repositório
    /// mexido por último (`activity`, a data do `.git`); por fim, a ordem da lista.
    static func recents(_ all: [Project], lastUsed: [String: Date], activity: [String: Date] = [:], limit: Int = 3) -> [Project] {
        func when(_ p: Project) -> (Int, Date) {
            if let d = lastUsed[p.path] { return (0, d) }
            if let d = activity[p.path] { return (1, d) }
            return (2, .distantPast)
        }
        let ranked = all.enumerated().sorted { a, b in
            let (wa, wb) = (when(a.element), when(b.element))
            if wa.0 != wb.0 { return wa.0 < wb.0 }
            if wa.1 != wb.1 { return wa.1 > wb.1 }
            return a.offset < b.offset
        }
        return Array(ranked.map(\.element).prefix(limit))
    }

    /// O que bate com o texto digitado. Primeiro os fixos, depois quem começa com o texto, depois quem o contém; entre iguais, o usado mais recentemente.
    static func matches(_ all: [Project], query: String, lastUsed: [String: Date], pinned: [String] = [], limit: Int = 4) -> [Project] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let hits = ProjectFilter.apply(all, query: q)
        func score(_ p: Project) -> Int {          // fixo antes de tudo; depois o nome igual, o que começa com o texto e o que o contém
            let name = p.name.lowercased()
            return (pinned.contains(p.path) ? 0 : 3) + (name == q ? 0 : (name.hasPrefix(q) ? 1 : 2))
        }
        return Array(hits.sorted {
            let (a, b) = (score($0), score($1))
            if a != b { return a < b }
            let (ua, ub) = (lastUsed[$0.path] ?? .distantPast, lastUsed[$1.path] ?? .distantPast)
            if ua != ub { return ua > ub }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }.prefix(limit))
    }
}

/// Os fixos do "Abrir": até 4 pastas, na ordem que você escolheu. Guardados nos Ajustes (é escolha sua; os recentes são derivados do uso).
@MainActor
final class LauncherPins: ObservableObject {
    static let limit = 4
    static let shared = LauncherPins(get: { Preferences.shared.settings.launcherPinned }, set: { Preferences.shared.settings.launcherPinned = $0 })
    @Published private(set) var paths: [String]
    private let write: ([String]) -> Void

    init(get: () -> [String], set: @escaping ([String]) -> Void) { paths = get(); write = set }

    var isFull: Bool { paths.count >= Self.limit }
    func isPinned(_ path: String) -> Bool { paths.contains(path) }

    /// Fixa ou desafixa. Cheio, fixar não faz nada (a tela avisa "máximo de 4").
    func toggle(_ path: String) {
        if let i = paths.firstIndex(of: path) { paths.remove(at: i) } else if !isFull { paths.append(path) } else { return }
        write(paths)
    }

    /// Anda uma casa para a esquerda (-1) ou para a direita (+1).
    func move(_ path: String, by step: Int) {
        guard let i = paths.firstIndex(of: path) else { return }
        let j = i + step
        guard paths.indices.contains(j) else { return }
        paths.swapAt(i, j); write(paths)
    }
}

/// A última vez que cada repositório foi mexido, pela data dos arquivos do `.git` (HEAD, index e FETCH_HEAD). Só os recentes do "Abrir"
/// usam, quando o Filchr ainda não tem o histórico de uso. Lê o disco: guardado por 5 minutos.
@MainActor
enum GitActivity {
    private static var cache: (at: Date, paths: [String], dates: [String: Date])?

    static func lastTouched(_ paths: [String], now: Date = Date(), fm: FileManager = .default) -> [String: Date] {
        if let c = cache, c.paths == paths, now.timeIntervalSince(c.at) < 300 { return c.dates }
        var out: [String: Date] = [:]
        for path in paths {
            guard let git = GitBranch.gitDirectory(of: URL(fileURLWithPath: path), fm: fm) else { continue }
            let dates = ["HEAD", "index", "FETCH_HEAD"].compactMap { (try? fm.attributesOfItem(atPath: git.appendingPathComponent($0).path))?[.modificationDate] as? Date }
            if let latest = dates.max() { out[path] = latest }
        }
        cache = (now, paths, out)
        return out
    }
}

/// Quando cada pasta abriu um terminal ou um Claude pela última vez (o ranking dos recentes). Só datas, por caminho; guarda as 50 mais novas.
@MainActor
final class ProjectUsage: ObservableObject {
    static let shared = ProjectUsage()
    static let key = "filchr.projects.lastUsed.v1"
    private let defaults: UserDefaults
    @Published private(set) var lastUsed: [String: Date]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.dictionary(forKey: Self.key) as? [String: Double] ?? [:]
        lastUsed = raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    func record(_ path: String, at date: Date = Date()) {
        lastUsed[path] = date
        if lastUsed.count > 50 {
            let keep = lastUsed.sorted { $0.value > $1.value }.prefix(50)
            lastUsed = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        defaults.set(lastUsed.mapValues(\.timeIntervalSince1970), forKey: Self.key)
    }
}

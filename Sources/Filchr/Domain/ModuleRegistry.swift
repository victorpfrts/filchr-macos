import Foundation
import Combine

/// Quem produz alertas. Cada módulo (agentes, música, notas...) expõe o retrato atual dos seus alertas; a casca só lê.
@MainActor
protocol AlertSource: AnyObject {
    var alerts: [Alert] { get }
}

struct ModuleInfo: Identifiable, Equatable {
    let id: ModuleID
    var title: String
    var symbol: String                 // glifo do módulo (neutro)
    var isPro = false
    var enabledByDefault = true
}

/// Quando a ligação de um módulo já mora em outro lugar (ex.: o interruptor da música nos Ajustes), o registro consulta e
/// grava lá, em vez de manter uma segunda cópia da escolha.
struct ExternalSwitch {
    let get: () -> Bool
    let set: (Bool) -> Void
}

/// Uma aba da pílula aberta.
enum ModuleTab: Equatable, Identifiable {
    case module(ModuleInfo)
    var id: String { switch self { case .module(let m): return m.id.rawValue } }
    var title: String { switch self { case .module(let m): return m.title } }
}

/// A casca consulta o registro, e não cada módulo: quais estão ligados, quais abas existem e qual alerta ocupa a asa.
@MainActor
final class ModuleRegistry: ObservableObject {
    struct Entry {
        let info: ModuleInfo
        let source: AlertSource?
        let external: ExternalSwitch?
    }

    static let overridesKey = "filchr.modules.enabled"
    static let orderKey = "filchr.modules.order"

    @Published private(set) var entries: [Entry] = []
    @Published private var overrides: [ModuleID: Bool]
    @Published private var order: [String]            // a ordem das abas que o usuário escolheu (módulos novos entram no fim)
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.overridesKey) as? [String: Bool] ?? [:]
        overrides = Dictionary(uniqueKeysWithValues: saved.map { (ModuleID(rawValue: $0.key), $0.value) })
        order = defaults.stringArray(forKey: Self.orderKey) ?? []
    }

    /// Registra (ou substitui) um módulo, mantendo a posição de quem já existia.
    func register(_ info: ModuleInfo, source: AlertSource? = nil, external: ExternalSwitch? = nil) {
        let entry = Entry(info: info, source: source, external: external)
        if let i = entries.firstIndex(where: { $0.info.id == info.id }) { entries[i] = entry } else { entries.append(entry) }
    }

    func isEnabled(_ id: ModuleID) -> Bool {
        guard let entry = entries.first(where: { $0.info.id == id }) else { return false }
        if let external = entry.external { return external.get() }
        return overrides[id] ?? entry.info.enabledByDefault
    }

    func setEnabled(_ id: ModuleID, _ on: Bool) {
        if let external = entries.first(where: { $0.info.id == id })?.external {
            external.set(on); objectWillChange.send(); return
        }
        overrides[id] = on
        defaults.set(Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value) }), forKey: Self.overridesKey)
    }

    /// Todos os módulos na ordem do usuário (os que ele nunca moveu seguem a ordem de registro, depois dos que ele ordenou).
    var orderedEntries: [Entry] {
        func rank(_ e: Entry) -> Int { order.firstIndex(of: e.info.id.rawValue) ?? Int.max }
        return entries.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Anda uma posição para cima (-1) ou para baixo (+1) na lista de módulos. Fora dos limites não faz nada.
    func move(_ id: ModuleID, by step: Int) {
        var ids = orderedEntries.map(\.info.id.rawValue)
        guard let i = ids.firstIndex(of: id.rawValue), ids.indices.contains(i + step) else { return }
        ids.swapAt(i, i + step)
        order = ids
        defaults.set(ids, forKey: Self.orderKey)
    }

    var enabledEntries: [Entry] { orderedEntries.filter { isEnabled($0.info.id) } }

    var tabs: [ModuleTab] { enabledEntries.map { ModuleTab.module($0.info) } }

    /// O que uma aba deve sinalizar quando está fechada: "precisa de você" (tem prioridade) ou erro. Informativo não sinaliza.
    func attention(for tab: ModuleTab, now: Date = .now) -> UIState? {
        let entries: [Entry]
        switch tab {
        case .module(let m): entries = enabledEntries.filter { $0.info.id == m.id }
        }
        let states = entries.flatMap { $0.source?.alerts ?? [] }.filter { $0.isActive(at: now) }.compactMap(\.state)
        if states.contains(.needsYou) { return .needsYou }
        return states.contains(.error) ? .error : nil
    }

    func alerts() -> [Alert] { enabledEntries.flatMap { $0.source?.alerts ?? [] } }

    func selection(priority: AlertPriority = .standard, now: Date = .now) -> AlertSelection {
        AlertArbiter.select(alerts(), priority: priority, now: now)
    }
}

extension ModuleRegistry {
    /// O registro do app: agentes e música. O interruptor da música continua nos Ajustes (sem uma segunda cópia da escolha).
    static func standard(store: SessionStore, music: MusicStore, defaults: UserDefaults = .standard, notes: Bool = false, projects: Bool = false, ci: Bool = false, ciSource: AlertSource? = nil,
                         calendarSource: AlertSource? = nil) -> ModuleRegistry {
        let r = ModuleRegistry(defaults: defaults)
        r.register(ModuleInfo(id: .agents, title: "Agentes", symbol: "agents"), source: AgentsAlertSource(store: store))
        r.register(ModuleInfo(id: .music, title: "Música", symbol: "music", enabledByDefault: false),
                   source: MusicAlertSource(music: music),
                   external: ExternalSwitch(get: { Preferences.shared.settings.musicEnabled },
                                            set: { Preferences.shared.settings.musicEnabled = $0 }))
        if notes {
            r.register(ModuleInfo(id: .notes, title: "Notas", symbol: "notes"),
                       external: ExternalSwitch(get: { Preferences.shared.settings.notesEnabled },
                                                set: { Preferences.shared.settings.notesEnabled = $0 }))
        }
        if projects {
            r.register(ModuleInfo(id: .projects, title: "Projetos", symbol: "folder"),
                       external: ExternalSwitch(get: { Preferences.shared.settings.projectsEnabled },
                                                set: { Preferences.shared.settings.projectsEnabled = $0 }))
        }
        if ci {
            r.register(ModuleInfo(id: .ci, title: "Repos", symbol: "ci"), source: ciSource,
                       external: ExternalSwitch(get: { Preferences.shared.settings.ciEnabled },
                                                set: { Preferences.shared.settings.ciEnabled = $0 }))
        }
        if let calendarSource {          // calendário: sem aba própria; a faixa e o rodapé do notch, e o compromisso perto na asa
            r.register(ModuleInfo(id: .calendar, title: "Calendário", symbol: "calendar", enabledByDefault: false), source: calendarSource,
                       external: ExternalSwitch(get: { Preferences.shared.settings.calendarEnabled },
                                                set: { Preferences.shared.settings.calendarEnabled = $0 }))
        }
        return r
    }
}

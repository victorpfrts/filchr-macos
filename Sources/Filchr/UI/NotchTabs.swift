import SwiftUI

// As abas do notch (alvos, itens, quais existem e qual está escolhida), o acesso à casca pelo Environment e a restauração da última vista.
// Moradia própria desde 2026-10-09: antes ficavam no fim do ShellState.swift, que passava de 550 linhas.

private struct ShellKey: EnvironmentKey { static let defaultValue: ShellState? = nil }

extension EnvironmentValues {
    var shell: ShellState? {
        get { self[ShellKey.self] }
        set { self[ShellKey.self] = newValue }
    }
}

/// O destino de uma aba: uma das visões que já existiam (agentes, música, agora) ou o módulo de Notas.
enum TabTarget: Equatable {
    case view(ViewMode)
    case notes
    case projects
    case ci
    case terminals          // notch novo: os terminais abertos no Filchr
}

struct TabItem: Identifiable {
    let target: TabTarget
    let title: String
    let tab: ModuleTab?
    var id: String { switch target { case .view(let m): return m.rawValue; case .notes: return "notes"; case .projects: return "projects"; case .ci: return "ci"; case .terminals: return "terminals" } }
}

extension ModuleTab {
    var target: TabTarget? {
        switch self {
        case .module(let m):
            if m.id == .agents { return .view(.claude) }
            if m.id == .music { return .view(.spotify) }
            if m.id == .notes { return .notes }
            if m.id == .projects { return .projects }
            if m.id == .ci { return .ci }
            return nil
        }
    }
}

@MainActor
enum NotchTabs {
    /// As abas que valem agora: as do registro (ordem, nomes, ligados), menos as visões que dependem de música quando nada toca.
    /// Sem registro (previews e testes de captura), o padrão de sempre.
    static func items(modules: ModuleRegistry?, music: MusicStore, newNotch: Bool? = nil) -> [TabItem] {
        let fromRegistry = modules?.tabs.compactMap { t in t.target.map { TabItem(target: $0, title: t.title, tab: t) } } ?? []
        if newNotch ?? Preferences.shared.settings.notchTabs { return newNotchItems(fromRegistry: fromRegistry, music: music) }
        let list = fromRegistry.isEmpty ? ViewMode.defaultTabs.map { TabItem(target: .view($0.mode), title: $0.title, tab: nil) } : fromRegistry
        return list.filter {
            if case .view(let mode) = $0.target { return music.availableModes.contains(mode) }
            return true
        }
    }

    /// Notch novo (ADR 2026-11-16): sempre Agentes e Terminais; Repos se o módulo estiver ligado. Música, Notas e Projetos saem das abas
    /// (a música vira faixa, Projetos vira o "＋ Novo" do cabeçalho). Agentes com música tocando é a visão com a faixa.
    static func newNotchItems(fromRegistry: [TabItem], music: MusicStore) -> [TabItem] {
        var list = [TabItem(target: .view(music.hasMusic ? .mesclado : .claude), title: "Agentes", tab: fromRegistry.first { $0.target == .view(.claude) }?.tab),
                    TabItem(target: .terminals, title: "Terminais", tab: nil)]
        if let ci = fromRegistry.first(where: { $0.target == .ci }) { list.append(TabItem(target: .ci, title: "Repos", tab: ci.tab)) }
        return list
    }

    /// As faixas extras da lista aberta: com a aba Notas escolhida, o painel de notas ocupa tudo.
    static func extras(music: MusicStore, pending: Int, modules: ModuleRegistry?, shell: ShellState?, sessionsEmpty: Bool, sessions: [AgentSession] = [], usage: Bool = false, showAll: Bool = false) -> ListExtras {
        var e = extrasWithoutUsage(music: music, pending: pending, modules: modules, shell: shell, sessionsEmpty: sessionsEmpty, sessions: sessions, showAll: showAll, usage: usage)
        e.usage = e.unified ? false : usage          // na tela única o uso vai no rodapé dela (já está na altura do painel)
        e.footerMusic = e.terminal && music.listExtras.strip && music.nowPlaying != nil          // com o terminal à vista a música também fica no rodapé (ADR 2026-11-24)
        e.ticker = shell?.ticker?.current != nil          // a faixa de notícias existe em qualquer aba: sem isso a pílula fechada não crescia e a frase caía sobre o notch
        return e
    }

    /// O modelo da tela única (notch novo): o mesmo para a altura da pílula e para a tela.
    static func unifiedModel(music: MusicStore, modules: ModuleRegistry?, shell: ShellState, sessions: [AgentSession], showAll: Bool, usage: Bool = false) -> UnifiedNotchModel {
        let azureOn = items(modules: modules, music: music, newNotch: true).contains { $0.target == .ci }
        return UnifiedNotchModel.make(sessions: sessions, shell: shell, showAll: showAll, music: music.listExtras.strip && music.nowPlaying != nil, azureOn: azureOn, usage: usage)
    }

    private static func extrasWithoutUsage(music: MusicStore, pending: Int, modules: ModuleRegistry?, shell: ShellState?, sessionsEmpty: Bool, sessions: [AgentSession], showAll: Bool, usage: Bool) -> ListExtras {
        // Com a janela de aplicativo aberta o terminal está nela (uma view de terminal só cabe numa janela): a pílula mostra a lista de sempre.
        let items = items(modules: modules, music: music, newNotch: shell?.newNotch())
        if shell?.terminal != nil, shell?.isFullscreen != true { return ListExtras(tabs: items.count >= 2 && !items.contains { $0.target == .terminals }, terminal: true) }          // no notch novo não há abas: o terminal ocupa a pílula e a seta volta à tela única          // com mais de uma aba, a barra de abas fica acima do terminal
        let newNotch = items.contains { $0.target == .terminals }
        if newNotch, let shell {          // notch em tela única: Agora, Azure no seu nome e "Abrir", sem abas (ADR 2026-11-16, revisão)
            var e = ListExtras()
            e.unified = true
            e.panelHeight = unifiedModel(music: music, modules: modules, shell: shell, sessions: sessions, showAll: showAll, usage: usage).height
            e.ticker = shell.ticker?.current != nil
            return e
        }
        if let shell, shell.showsProjects(), newNotch || items.contains(where: { $0.target == .projects }) {          // no notch novo, Projetos é o "＋ Novo" (sem aba)
            var e = ListExtras(tabs: true, projects: true)
            e.panelHeight = PanelHeights.projects(catalog: shell.projects, ui: shell.projectsUI, hasChips: !newNotch && !shell.terminalList.isEmpty)
            return e
        }
        if newNotch, let shell, shell.showsTerminals() {
            var e = ListExtras(tabs: true)
            e.terminals = true
            e.panelHeight = PanelHeights.terminals(count: shell.plainTerminals.count, exited: shell.exitedPlainTerminalCount)
            return e
        }
        if let shell, shell.showsCI(), items.contains(where: { $0.target == .ci }) {
            var e = ListExtras(tabs: true, ci: true)
            if newNotch { e.panelHeight = PanelHeights.repos(alerts: shell.ciAlerts?.notchAlerts.count ?? 0, items: shell.ci?.snapshot?.board?.myItems.count ?? 0) }          // notch novo: avisos e itens no seu nome, na altura deles
            return e
        }
        if !newNotch, let shell, shell.showsNotes(sessionsEmpty: sessionsEmpty, hasMusic: music.hasMusic), items.contains(where: { $0.target == .notes }) {
            var e = ListExtras(tabs: true, notes: true)
            e.panelHeight = PanelHeights.notes(mode: shell.notesUI.mode, active: shell.notes.active.count, trashed: shell.notes.trashed.count)
            return e
        }
        var e = music.listExtras(pending: pending)
        e.tabs = items.count >= 2
        if newNotch { e.thinStrip = e.strip }
        e.ticker = shell?.ticker?.current != nil
        if let shell, !e.player { e.history = PanelHeights.history(count: shell.recentConversations(live: sessions).count, expanded: shell.historyExpanded) }
        return e
    }
}


/// Em qual aba o notch novo abre (ADR 2026-11-16, decisão 9). Puro e testável.
/// - Terminal à vista: fica nele (você está falando com o Claude).
/// - Pedido de aprovação: Agentes.
/// - Pendência de CI (quebra, conflito, mudanças pedidas, aprovação de ambiente) que ainda não puxou a aba: Repos. Depois de vista, não puxa de novo.
/// - Senão: a última aba usada (nada muda).
enum OpeningTab {
    enum Pull: Equatable { case none, agents, repos(Set<String>) }

    static func decide(terminalOnScreen: Bool, pending: Int, ciProblems: [String], alreadyPulled: Set<String>, hasRepos: Bool) -> Pull {
        if terminalOnScreen { return .none }
        if pending > 0 { return .agents }
        let fresh = Set(ciProblems).subtracting(alreadyPulled)
        if hasRepos, !fresh.isEmpty { return .repos(fresh) }
        return .none
    }
}

/// Ao voltar o mouse para o notch: reabrir o terminal ou a conversa em que você estava? Decisão pura (testável).
enum LastViewRestore {
    enum Action: Equatable { case none, openConversation(String) }

    /// - O terminal que estava à vista continua à vista (a pílula só não o esconde ao recolher); aqui só se decide a CONVERSA.
    /// - Não reabre se a opção está desligada, se já há algo à vista, se há pedido de aprovação esperando (o cartão dele deve aparecer, não a conversa
    ///   de antes) ou se a sessão da conversa já não existe.
    static func decide(remember: Bool, terminalOnScreen: Bool, conversationOpen: Bool, lastOpenedID: String?, sessionIDs: [String], hasPendingApproval: Bool) -> Action {
        guard remember, !terminalOnScreen, !conversationOpen, !hasPendingApproval, let id = lastOpenedID, sessionIDs.contains(id) else { return .none }
        return .openConversation(id)
    }
}

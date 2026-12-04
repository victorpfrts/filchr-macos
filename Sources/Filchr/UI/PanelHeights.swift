import SwiftUI

/// Estado da aba Projetos que antes morava só na tela. Agora vive na casca para o tamanho da pílula (que quem desenha e quem
/// calcula a área do mouse precisam saber) sair dos mesmos números que a tela usa: uma fonte só.
@MainActor
final class ProjectsUIState: ObservableObject {
    struct Pending: Identifiable { let path: String; var asGroup: Bool; var id: String { path } }
    struct StatusLine { var text: String; var isError: Bool }

    @Published var query = ""
    @Published var expanded: Set<String> = []        // grupos abertos
    @Published var showNonGit: Set<String> = []      // grupos que mostram também as pastas sem .git
    @Published var pending: [Pending] = []           // pastas escolhidas esperando "projeto ou grupo"
    @Published var status: StatusLine?
    @Published var onlyChanges: Set<String> = []     // projetos cuja árvore mostra só o que o git mudou (o filtro "Só mudanças")
    @Published var expandedProject: String?          // tela cheia: o projeto aberto com Mudanças e Arquivos sob ele
    @Published var changesOpen = false
    @Published var sessionOpen = false               // a seção "Sessão" (o que o Claude mudou desde o início da sessão)
    @Published var filesOpen = true                  // a aba à vista do painel de baixo da barra lateral: Arquivos, como no desenho
    @Published var openFolders: Set<String> = []      // pastas abertas na árvore, como "projeto|caminho/relativo"
    @Published var diff: DiffTarget?                 // o diff aberto (ocupa o lugar do terminal)
    @Published var listFocused = false               // tela cheia: a lista tem o foco do teclado (setas, ⏎ e Esc valem nela sem clicar na busca)
    @Published var cursor: String?                   // tela cheia: o item (projeto, seção, mudança ou arquivo) sob o teclado; nil = o projeto escolhido
    @Published var selected: String?                 // caminho do projeto escolhido pelo teclado; nil = o primeiro da lista

    /// Mostra só uma seção do projeto aberto (Arquivos, Mudanças ou Sessão): são as abas do painel de baixo da barra lateral.
    func show(_ kind: ProjectsMetrics.ProjectSection) { changesOpen = kind == .changes; filesOpen = kind == .files; sessionOpen = kind == .session }

    /// Ao recolher a pílula a tela volta limpa (busca, grupos abertos, perguntas pendentes), como antes.
    func reset() { query = ""; expanded = []; showNonGit = []; pending = []; status = nil; selected = nil; cursor = nil; diff = nil }
}

/// O modo do painel de Notas (lista, editor, lixeira), na casca pelo mesmo motivo.
@MainActor
final class NotesUIState: ObservableObject {
    @Published var mode: NotesPanelMode = .list
}

/// O que a lista de projetos mostra, a partir dos dados e do estado: usado pela tela e pelo cálculo de altura.
/// A lista é plana: projetos soltos são linhas; um grupo é um cabeçalho de seção seguido das suas pastas, também em linhas.
enum ProjectsMetrics {
    static let rowHeight: CGFloat = 26          // linha de um texto só (nome e, à direita, branch/±): a mesma altura dos arquivos sob o projeto (`subRowHeight`)
    static let headerHeight: CGFloat = 28
    static let toggleHeight: CGFloat = 28
    static let hintHeight: CGFloat = 14         // linha de atalhos no pé da lista
    static let usualBranches: Set<String> = ["main", "master", "develop", "dev", "trunk"]

    enum Item: Identifiable {
        case single(Project)
        case header(Project, open: Bool)
        case kid(Project)
        case toggle(Project, hidden: Int, showing: Bool)
        case sub(SubItem)

        var id: String {
            switch self {
            case .single(let p): return "s|" + p.path
            case .header(let p, _): return "h|" + p.path
            case .kid(let p): return "k|" + p.path
            case .toggle(let p, _, _): return "t|" + p.path
            case .sub(let s): return s.id
            }
        }
        var height: CGFloat {
            switch self {
            case .single, .kid: return ProjectsMetrics.rowHeight
            case .header: return ProjectsMetrics.headerHeight
            case .toggle: return ProjectsMetrics.toggleHeight
            case .sub(let s): return s.height
            }
        }
        var isSub: Bool { if case .sub = self { return true }; return false }
        /// Linhas que o teclado alcança (cabeçalhos e a linha "sem git" não são projetos).
        var project: Project? { switch self { case .single(let p), .kid(let p): return p; default: return nil } }
    }

    /// O que aparece sob um projeto aberto na tela cheia (variação A): as seções Mudanças e Arquivos e as linhas delas.
    enum ProjectSection: Equatable { case changes, session, files }
    enum SubItem: Identifiable, Equatable {
        case section(project: String, kind: ProjectSection, title: String, open: Bool)
        case change(project: String, row: DiffPresentation.Row)
        case sessionChange(project: String, row: DiffPresentation.Row)          // o que mudou desde o início da sessão do Claude
        case file(project: String, row: FileTreeRow)
        case note(project: String, id: String, text: String)
        case chip(project: String)          // o filtro "Só mudanças ✕" no topo da árvore
        case branch(project: String)        // a branch inteira do projeto aberto, no topo da árvore

        var id: String {
            switch self {
            case .section(let p, let k, _, _): return "ss|\(p)|\(k)"
            case .change(let p, let r): return "sc|\(p)|\(r.path)"
            case .sessionChange(let p, let r): return "sx|\(p)|\(r.path)"
            case .file(let p, let r): return "sf|\(p)|\(r.id)"
            case .note(let p, let id, _): return "sn|\(p)|\(id)"
            case .chip(let p): return "sk|\(p)"
            case .branch(let p): return "sb|\(p)"
            }
        }
        var height: CGFloat {
            switch self { case .section: return ProjectsMetrics.sectionHeight; case .change, .sessionChange, .file: return ProjectsMetrics.subRowHeight; case .note: return ProjectsMetrics.noteHeight; case .chip: return ProjectsMetrics.sectionHeight; case .branch: return ProjectsMetrics.noteHeight }
        }
    }

    static let sectionHeight: CGFloat = 26
    static let subRowHeight: CGFloat = rowHeight          // projeto e arquivos com a mesma altura
    static let noteHeight: CGFloat = 22

    static func searching(_ query: String) -> Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Os repositórios primeiro; as pastas sem .git ficam atrás de uma linha. Numa busca, ou num grupo sem repositório, aparece tudo.
    static func visibleKids(_ p: Project, searching: Bool, showNonGit: Bool) -> [Project] {
        let git = p.children.filter { $0.branch != nil }, other = p.children.filter { $0.branch == nil }
        return (searching || git.isEmpty || showNonGit) ? git + other : git
    }

    static func hasToggleRow(_ p: Project, searching: Bool) -> Bool {
        !searching && p.children.contains { $0.branch != nil } && p.children.contains { $0.branch == nil }
    }

    static func isOpen(_ p: Project, searching: Bool, expanded: Set<String>) -> Bool { p.isGroup && (searching || expanded.contains(p.path)) }

    /// Branch só quando diz algo: a de sempre (main, master, develop…) é ruído; a de trabalho é informação.
    static func notableBranch(_ branch: String?) -> String? {
        guard let b = branch, !usualBranches.contains(b.lowercased()) else { return nil }
        return b
    }

    /// Todas as linhas da lista, na ordem do usuário.
    @MainActor static func items(projects: [Project], ui: ProjectsUIState, expansion: [String: [SubItem]] = [:]) -> [Item] {
        let q = searching(ui.query)
        var out: [Item] = []
        func subs(_ p: Project) -> [Item] { (expansion[p.path] ?? []).map { .sub($0) } }
        for p in ProjectFilter.apply(projects, query: ui.query) {
            guard p.isGroup, p.exists else { out.append(.single(p)); out += subs(p); continue }
            let open = isOpen(p, searching: q, expanded: ui.expanded)
            out.append(.header(p, open: open))
            guard open else { continue }
            let showing = ui.showNonGit.contains(p.path)
            let kids = visibleKids(p, searching: q, showNonGit: showing)
            for k in kids { out.append(.kid(k)); out += subs(k) }
            if hasToggleRow(p, searching: q) { out.append(.toggle(p, hidden: p.children.count - kids.count, showing: showing)) }
        }
        return out
    }

    static func listHeight(_ items: [Item]) -> CGFloat { items.reduce(0) { $0 + $1.height } }

    /// Os itens que o teclado alcança na tela cheia: projetos, seções, mudanças e arquivos (cabeçalhos de grupo, notas e a linha "sem git" não).
    static func navigableIDs(_ items: [Item]) -> [String] {
        items.compactMap { item in
            switch item {
            case .single, .kid: return item.id
            case .sub(.section), .sub(.change), .sub(.sessionChange), .sub(.file): return item.id
            case .header, .toggle, .sub(.note), .sub(.chip), .sub(.branch): return nil
            }
        }
    }

    /// O caminho do projeto de um id de linha ("s|/p" ou "k|/p"); nil para os outros itens.
    static func projectPath(ofID id: String) -> String? {
        id.hasPrefix("s|") || id.hasPrefix("k|") ? String(id.dropFirst(2)) : nil
    }

    /// Move o cursor entre os itens alcançáveis. Sem cursor, parte do primeiro. Nas pontas, para.
    static func moveCursor(current: String?, ids: [String], by step: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        let i = current.flatMap { ids.firstIndex(of: $0) } ?? 0
        return ids[min(max(i + step, 0), ids.count - 1)]
    }

    /// Move a escolha do teclado entre os projetos alcançáveis. Sem escolha, parte do primeiro. Nas pontas, para.
    static func moveSelection(current: String?, paths: [String], by step: Int) -> String? {
        guard !paths.isEmpty else { return nil }
        let i = current.flatMap { paths.firstIndex(of: $0) } ?? 0
        return paths[min(max(i + step, 0), paths.count - 1)]
    }
}

/// A altura que cada painel pede pelo conteúdo, até o limite de sempre (acima dele, o painel rola por dentro).
/// Como a lista de Agentes: sem itens, a pílula encolhe; com itens, cresce até o limite.
enum PanelHeights {
    static let sectionHeader: CGFloat = 16
    static let gap: CGFloat = 6
    static let emptyState: CGFloat = 92
    static let slack: CGFloat = 4
    static let terminalRow: CGFloat = 46

    /// O bloco "Recentes" da lista de Agentes: recolhido é só o título (o respiro de cima e a linha "Recentes · N"); aberto, até 7 linhas e o resto rola. 0 sem conversas.
    static func history(count: Int, expanded: Bool) -> CGFloat {
        guard count > 0 else { return 0 }
        guard expanded else { return 8 + NotchLayout.historyHeader + NotchLayout.historyBottom }
        let rows = min(count, NotchLayout.historyExpandedRows)
        return 8 + NotchLayout.historyHeader + NotchLayout.historyGap + CGFloat(rows) * NotchLayout.historyRow + CGFloat(rows - 1) * NotchLayout.historyGap
    }

    @MainActor static func projects(catalog: ProjectCatalog?, ui: ProjectsUIState, hasChips: Bool) -> CGFloat {
        guard let catalog else { return NotchLayout.projectsPanel }
        let items = ProjectsMetrics.items(projects: catalog.projects, ui: ui)
        let body: CGFloat = !ui.pending.isEmpty ? 150
            : (items.isEmpty ? emptyState + 28 : ProjectsMetrics.listHeight(items) + 8 + ProjectsMetrics.hintHeight)
        let status: CGFloat = ui.status == nil ? 0 : 22
        let total = (hasChips ? ProjectsPanel.chipsRow : 0) + 34 + 8 + body + status
        return min(NotchLayout.projectsPanel, total)
    }

    /// A aba Terminais do notch novo: um card de 44 pt por terminal (até 5, depois rola), a linha "Limpar" e, vazia, o convite.
    static func terminals(count: Int, exited: Int) -> CGFloat {
        guard count > 0 else { return 64 }
        let rows = CGFloat(min(count, 5)) * 44 + CGFloat(min(count, 5) - 1) * 6
        return rows + (exited > 0 ? 6 + 22 : 0)
    }

    /// A aba Repos do notch novo: a seção Avisos (se houver) e a seção "No seu nome", cada uma com título, linhas de 44 pt e a linha "+N";
    /// no pé, o atalho para o app. Sem nada, o recado. As contas de quantas linhas aparecem são as mesmas da tela (`ReposAlertsPanel.shown`).
    static func repos(alerts: Int, items: Int) -> CGFloat {
        let link: CGFloat = 6 + 22
        guard alerts + items > 0 else { return 64 + link }
        // Os filhos do VStack (espaço 6 entre eles): título (14) e linhas (44) de cada seção, a linha "+N" (18), o respiro entre seções (4), o Spacer e o atalho (22).
        var heights: [CGFloat] = []
        func section(_ n: Int, max: Int) {
            guard n > 0 else { return }
            let shown = min(n, max)
            heights.append(14); heights += Array(repeating: 44, count: shown); if n > shown { heights.append(18) }
        }
        section(alerts, max: ReposAlertsPanel.alertsShown)
        if alerts > 0 && items > 0 { heights.append(4) }
        section(items, max: ReposAlertsPanel.itemsShown)
        heights += [0, 22]          // o Spacer e o atalho para o app
        return heights.reduce(0, +) + CGFloat(heights.count - 1) * 6
    }

    static func notes(mode: NotesPanelMode, active: Int, trashed: Int) -> CGFloat {
        switch mode {
        case .editor: return NotchLayout.notesPanel
        case .list:
            let rows = active == 0 ? 84 : CGFloat(min(active, 4)) * 52
            return min(NotchLayout.notesPanel, 26 + 8 + rows + (trashed > 0 ? 8 + 20 : 0))
        case .trash:
            return min(NotchLayout.notesPanel, 34 + 8 + (trashed == 0 ? 60 : CGFloat(min(trashed, 4)) * 52))
        }
    }
}

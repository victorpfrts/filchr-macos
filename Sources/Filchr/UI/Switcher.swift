import SwiftUI

/// O trocador rápido (⌘K) da tela cheia: monta a lista de destinos (terminais, agentes de fora e pastas) e filtra pelo que se digita.
/// A montagem é pura (sem janela, sem processo), por isso os testes não precisam de terminal de verdade.
struct SwitcherItem: Identifiable, Equatable {
    enum Group: Int, CaseIterable {
        case waiting, open, external, folders, history
        var title: String {
            switch self {
            case .waiting: return "Esperando você"
            case .open: return "Abertos"
            case .external: return "Agentes de fora"
            case .folders: return "Pastas"
            case .history: return "Conversas antigas"
            }
        }
    }
    enum Target: Hashable { case terminal(ObjectIdentifier), agent(String), folder(String), history(String) }

    let target: Target
    let group: Group
    let title: String
    let subtitle: String
    let state: ClaudeTerminalState?     // só terminais com Claude
    let directory: String?              // para ⇧↩ (shell) e ⌘↩ (outro Claude) na mesma pasta
    var extra = ""                      // texto a mais para a busca (o projeto de uma conversa antiga)
    var git: GitStatus? = nil           // mudanças e commits à frente da pasta (o mesmo selo da lista de Projetos)
    var id: Target { target }
}

/// O que o trocador precisa saber de um terminal (o estado já derivado pelo ShellState).
struct SwitcherTerminal {
    let id: ObjectIdentifier
    let name: String
    let directory: String
    let kind: TerminalSession.Kind
    let state: ClaudeTerminalState?
    let exitCode: Int32?
}

enum SwitcherItems {
    static func build(terminals: [SwitcherTerminal], externalAgents: [AgentSession], folders: [Project], query: String, git: [String: GitStatus] = [:],
                      history: [ConversationSummary] = [], historyLimit: Int = 8) -> [SwitcherItem] {
        var items: [SwitcherItem] = terminals.map { t in
            let needsYou = t.exitCode == nil && (t.state == .waiting || t.state == .error)
            let sub: String
            if let code = t.exitCode { sub = code == 0 ? "saiu · ↩ reabre" : "saiu (código \(code)) · ↩ reabre" }
            else if let s = t.state { sub = s.label }
            else { sub = t.kind == .claude ? "Claude" : "terminal" }
            return SwitcherItem(target: .terminal(t.id), group: needsYou ? .waiting : .open, title: t.name, subtitle: sub, state: t.state, directory: t.directory)
        }
        items += externalAgents.map { s in
            SwitcherItem(target: .agent(s.id), group: .external, title: s.project, subtitle: "Claude em outro terminal · ler a conversa", state: nil, directory: nil)
        }
        let busy = Set(terminals.filter { $0.exitCode == nil }.map(\.directory))
        items += folderList(folders).filter { !busy.contains($0.path) }.map { p in
            SwitcherItem(target: .folder(p.path), group: .folders, title: p.name, subtitle: "\(abbreviate(p.path)) · sem terminal", state: nil, directory: p.path)
        }
        items = items.map { item in
            var i = item
            if let dir = item.directory, let g = git[dir], !g.isClean { i.git = g }
            return i
        }
        var out = filter(items, query: query)
        // As conversas antigas só aparecem quando você digita (são centenas: sem busca, só atrapalhariam), pelo título e pelo projeto.
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let q = normalize(query.trimmingCharacters(in: .whitespaces))
            out += history.filter { normalize($0.title + " " + $0.project).contains(q) }.prefix(historyLimit).map { c in
                SwitcherItem(target: .history(c.id), group: .history, title: c.title, subtitle: "\(c.project) · \(CIPresentation.age(c.updatedAt, now: Date())) · ↩ retomar", state: nil, directory: nil, extra: c.project)
            }
        }
        return out
    }

    /// Uma pasta-mãe (grupo) entra pelas pastas de dentro; o resto entra como está. Pastas que sumiram do disco ficam de fora.
    static func folderList(_ projects: [Project]) -> [Project] {
        projects.flatMap { $0.isGroup ? $0.children : [$0] }.filter(\.exists)
    }

    static func normalize(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) }

    /// Mantém os grupos (na ordem de `Group`) e, dentro de cada um, a ordem original; com texto, quem COMEÇA com ele vem antes de quem só contém.
    static func filter(_ items: [SwitcherItem], query: String) -> [SwitcherItem] {
        let q = normalize(query.trimmingCharacters(in: .whitespaces))
        var out: [SwitcherItem] = []
        for g in SwitcherItem.Group.allCases {
            let inGroup = items.filter { $0.group == g }
            if q.isEmpty { out += inGroup; continue }
            let hits = inGroup.filter { normalize($0.title + " " + $0.extra).contains(q) }
            out += hits.filter { normalize($0.title).hasPrefix(q) } + hits.filter { !normalize($0.title).hasPrefix(q) }
        }
        return out
    }

    private static func abbreviate(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }
}

/// O que um Enter faz: ↩ vai, ⇧↩ abre um shell na pasta, ⌘↩ abre outro Claude na pasta.
enum SwitcherCommit { case go, newShell, newClaude }

extension ShellState {
    /// Confirma um item do trocador. Devolve false se nada mudou (o item sumiu entre a lista e o Enter).
    @discardableResult
    func commitSwitcher(_ item: SwitcherItem, as how: SwitcherCommit) -> Bool {
        switch (how, item.directory) {
        case (.newShell, let dir?): openTerminal(.shell, in: dir, forceNew: true); return true
        case (.newClaude, let dir?): openTerminal(.claude, in: dir, forceNew: true); return true
        default: break
        }
        switch item.target {
        case .terminal(let id):
            guard let t = terminalList.first(where: { $0.id == id }) else { return false }
            if t.exitCode != nil, let dir = item.directory { end(t); openTerminal(t.kind, in: dir, forceNew: true) }     // saiu: reabre no lugar
            else { showTerminal(t) }
            return true
        case .agent(let id):
            choice = .views; fullscreenSelection = .agent(id); return true
        case .folder(let path):
            openTerminal(.claude, in: path); return true
        case .history(let id):
            openHistoryInFullscreen(id); return true
        }
    }
}

struct SwitcherView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var shell: ShellState
    var compact = false            // na pílula pequena: cabe na largura dela e a lista é mais curta
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var items: [SwitcherItem] {
        let terminals = shell.terminalList.map { t in
            SwitcherTerminal(id: t.id, name: shell.displayName(t), directory: t.directory, kind: t.kind, state: shell.claudeState(of: t), exitCode: t.exitCode)
        }
        let external = store.ordered.filter { shell.routeForOpening($0).terminal == nil }
        return SwitcherItems.build(terminals: terminals, externalAgents: external, folders: shell.projects?.projects ?? [], query: query, git: shell.projects?.gitStatus ?? [:],
                                   history: shell.recentConversations(live: store.sessions))
    }

    var body: some View {
        let list = items
        let sel = min(selected, max(0, list.count - 1))
        ZStack(alignment: .top) {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                    TextField("Ir para terminal, agente, pasta ou conversa antiga…", text: $query)
                        .textFieldStyle(.plain).font(.system(size: Typo.screen)).foregroundStyle(.white).focused($focused)
                        .onKeyPress(.downArrow) { selected = list.isEmpty ? 0 : (sel + 1) % list.count; return .handled }
                        .onKeyPress(.upArrow) { selected = list.isEmpty ? 0 : (sel - 1 + list.count) % list.count; return .handled }
                        .onKeyPress(.escape) { close(); return .handled }
                        .onKeyPress(keys: [.return], phases: .down) { press in
                            guard list.indices.contains(sel) else { return .handled }
                            commit(list[sel], press.modifiers.contains(.command) ? .newClaude : press.modifiers.contains(.shift) ? .newShell : .go)
                            return .handled
                        }
                    Text("esc").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                        .padding(.horizontal, 6).padding(.vertical, 3).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                Divider().overlay(Color.white.opacity(0.08))
                results(list, sel)
                Divider().overlay(Color.white.opacity(0.08))
                Text("↑↓ escolhe · ↩ abre · ⇧↩ novo terminal na pasta · ⌘↩ novo Claude")
                    .font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 9)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, compact ? 8 : 0)
            .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: Radius.panel).stroke(Color.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
            .padding(.top, compact ? 8 : 70)
        }
        .onAppear { focused = true; selected = 0; shell.projects?.refreshGit() }          // a lista já traz quem espera você no topo
        .onChange(of: query) { _, _ in selected = 0 }
    }

    @ViewBuilder private func results(_ list: [SwitcherItem], _ sel: Int) -> some View {
        if list.isEmpty {
            Text(query.isEmpty ? "Nada aberto e nenhuma pasta cadastrada. Adicione pastas em Ajustes (⌘,)." : "Nenhum terminal, agente ou pasta com “\(query)”")
                .font(.system(size: Typo.title)).foregroundStyle(.white.opacity(Ink.tertiary)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.vertical, 22).padding(.horizontal, 14)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: []) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            if i == 0 || list[i - 1].group != item.group {
                                Text(item.group.title.uppercased()).font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit().tracking(0.8)
                                    .foregroundStyle(.white.opacity(Ink.tertiary)).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
                            }
                            row(item, selected: i == sel).id(item.id)
                                .onHover { if $0 { selected = i } }
                                .onTapGesture { commit(item, .go) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: compact ? 150 : 330)
                .onChange(of: sel) { _, i in if list.indices.contains(i) { proxy.scrollTo(list[i].id) } }
            }
        }
    }

    private func row(_ item: SwitcherItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Circle().fill(dot(item)).frame(width: 9, height: 9).opacity(item.group == .folders || item.group == .history ? 0 : 1)
            VStack(alignment: .leading, spacing: 1) {
                highlighted(item.title).font(.system(size: Typo.title, weight: .semibold)).lineLimit(1)
                Text(item.subtitle).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let g = item.git {
                HStack(spacing: 6) {
                    if g.changed > 0 { Label("\(g.changed)", systemImage: "plusminus").foregroundStyle(Color.warn) }
                    if g.ahead > 0 { Label("\(g.ahead)", systemImage: "arrow.up").foregroundStyle(Color.ink2) }
                }
                .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().fixedSize()
                .help("Mudanças no git desta pasta")
            }
            if let st = item.state { ClaudeStateStar(state: st, size: 13) }
        }
        .foregroundStyle(.white).padding(.horizontal, 14).frame(minHeight: 42)
        .background(selected ? Color.white.opacity(0.09) : .clear).contentShape(Rectangle())
    }

    private func dot(_ item: SwitcherItem) -> Color {
        switch item.state {
        case .waiting: return Color(red: 0.88, green: 0.70, blue: 0.35)
        case .error: return Color(red: 0.90, green: 0.45, blue: 0.42)
        case .working: return Color(red: 0.42, green: 0.63, blue: 1)
        case .done: return Color(red: 0.37, green: 0.72, blue: 0.48)
        default: return .white.opacity(0.3)
        }
    }

    /// O trecho que bateu com a busca em destaque (âmbar).
    private func highlighted(_ title: String) -> Text {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let r = title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return Text(title) }
        return Text(title[..<r.lowerBound]) + Text(title[r]).foregroundColor(Color(red: 0.88, green: 0.70, blue: 0.35)) + Text(title[r.upperBound...])
    }

    private func commit(_ item: SwitcherItem, _ how: SwitcherCommit) {
        if !shell.isFullscreen, case .agent(let id) = item.target { store.open(id) }        // na pílula, a conversa abre como sempre
        else if !shell.isFullscreen, case .history(let id) = item.target, let c = shell.recentConversations(live: store.sessions).first(where: { $0.id == id }) { if !shell.resume(c) { store.openHistory(c) } }
        else { shell.commitSwitcher(item, as: how) }
        close()
    }

    private func close() { shell.closeSwitcher() }
}

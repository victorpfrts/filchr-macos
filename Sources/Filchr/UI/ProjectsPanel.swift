import SwiftUI

/// O módulo de Projetos dentro da pílula: as pastas que o usuário adicionou, numa lista plana e calma. Em repouso a linha é só
/// nome (e branch, se disser algo); os botões aparecem na linha sob o mouse ou escolhida pelo teclado (↑↓, ⏎ Claude, ⌘⏎ terminal, ⌥⏎ Terminal do macOS).
struct ProjectsPanel: View {
    @ObservedObject var catalog: ProjectCatalog
    @ObservedObject var store: SessionStore
    let opener: ProjectOpener
    @ObservedObject var shell: ShellState
    @ObservedObject private var ui: ProjectsUIState        // busca, grupos abertos e perguntas pendentes moram na casca (o tamanho da pílula depende deles)
    @FocusState private var focused: Bool

    /// `showsChips: false` na tela cheia, onde a fileira de terminais já está no topo (sem isto ela aparecia duas vezes).
    let showsChips: Bool
    /// Na pílula a lista é só para achar e iniciar (terminal, Claude); ler, ver diff e editar é no app (↗). Na tela cheia a lista se abre em Mudanças, Sessão e Arquivos.
    let compact: Bool

    init(catalog: ProjectCatalog, store: SessionStore, opener: ProjectOpener, shell: ShellState, showsChips: Bool = true, compact: Bool = true) {
        self.catalog = catalog; self.store = store; self.opener = opener; self.shell = shell; ui = shell.projectsUI; self.showsChips = showsChips; self.compact = compact
    }

    private typealias PendingFolder = ProjectsUIState.Pending
    private var query: String { get { ui.query } nonmutating set { ui.query = newValue } }
    private var expanded: Set<String> { get { ui.expanded } nonmutating set { ui.expanded = newValue } }
    private var showNonGit: Set<String> { get { ui.showNonGit } nonmutating set { ui.showNonGit = newValue } }
    private var pending: [PendingFolder] { get { ui.pending } nonmutating set { ui.pending = newValue } }
    private var status: ProjectsUIState.StatusLine? { get { ui.status } nonmutating set { ui.status = newValue } }

    /// O espaço da lista dentro do painel de altura máxima: o painel menos a busca, o respiro, a linha de atalhos e o que estiver acima ou abaixo.
    static func available(chips: Bool, status: Bool) -> CGFloat {
        NotchLayout.projectsPanel - 34 - 8 - (chips ? chipsRow : 0) - (status ? 22 : 0) - 8 - ProjectsMetrics.hintHeight
    }
    static let chipsRow: CGFloat = 32                     // fileira de terminais abertos (24 + espaço)

    private var shown: [Project] { ProjectFilter.apply(catalog.projects, query: query) }
    private var items: [ProjectsMetrics.Item] { ProjectsMetrics.items(projects: catalog.projects, ui: ui, expansion: expansion) }

    /// Tela cheia: sob o projeto aberto, a árvore de arquivos com as mudanças do git DENTRO dela (letra do status e +/− no arquivo, contagem na pasta)
    /// e, com o filtro "Só mudanças", só o que mudou. Não há mais seções nem abas (ADR 2026-10-28). Na pílula não há expansão.
    private var expansion: [String: [ProjectsMetrics.SubItem]] {
        guard !compact, let path = ui.expandedProject else { return [:] }
        let status = catalog.gitStatus[path]
        let rows = DiffPresentation.rows(changes: status?.changes ?? [], stats: shell.changes.stats[path])
        let only = ui.onlyChanges.contains(path)
        var subs: [ProjectsMetrics.SubItem] = []
        // a branch mora na linha do projeto (ao lado do nome), não numa linha só dela
        if only { subs.append(.chip(project: path)) }
        if only, status == nil { subs.append(.note(project: path, id: "nogit", text: "Sem git nesta pasta.")); return [path: subs] }
        if let listing = shell.files.listings[path] {
            let details = Dictionary(rows.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            let tree = shell.files.rows(root: path, expanded: shell.openFolders(of: path), changed: Set(rows.map(\.path)), details: details, onlyChanges: only)
            if tree.isEmpty { subs.append(.note(project: path, id: "empty", text: only ? "Sem mudanças." : "Pasta sem arquivos.")) }
            subs += tree.map { .file(project: path, row: $0) }
            if let cut = DiffPresentation.listCut(shown: rows.count, total: status?.changes.count ?? 0), only { subs.append(.note(project: path, id: "cut", text: cut)) }
            if listing.truncated { subs.append(.note(project: path, id: "trunc", text: "Lista cortada em \(FileLimits.maxTreeEntries.formatted(.number.locale(Locale(identifier: "pt_BR")))) arquivos.")) }
        } else { subs.append(.note(project: path, id: "loading", text: "Carregando…")) }
        return [path: subs]
    }
    private var searching: Bool { ProjectsMetrics.searching(query) }
    private var navigablePaths: [String] { items.compactMap { $0.project?.path } }
    /// A linha escolhida pelo teclado (ou a primeira, para o Enter já ter para onde ir).
    private var effectiveSelection: String? { ui.selected.flatMap { navigablePaths.contains($0) ? $0 : nil } ?? navigablePaths.first }

    /// Abre a linha escolhida (ou o primeiro resultado) no modo pedido.
    private func launchSelected(_ mode: LaunchKind) {
        let target = effectiveSelection.flatMap { path in items.compactMap(\.project).first { $0.path == path } } ?? shown.first
        guard let p = target else { return }
        switch mode {
        case .claude: launch(p, .claude)
        case .shell: launch(p, .shell)
        case .external: launchExternal(p, .claude)
        }
    }
    private enum LaunchKind { case claude, shell, external }

    // MARK: teclado na lista (tela cheia: projetos, seções, mudanças e arquivos)

    private var navigableIDs: [String] { ProjectsMetrics.navigableIDs(items) }
    /// O item sob o teclado: o cursor, ou o projeto escolhido.
    private var cursorID: String? {
        if let c = ui.cursor, navigableIDs.contains(c) { return c }
        return effectiveSelection.flatMap { path in items.first(where: { $0.project?.path == path })?.id }
    }

    private func projectAt(path: String) -> Project? { catalog.projects.flatMap { $0.isGroup ? $0.children : [$0] }.first { $0.path == path } }

    /// Uma tecla da lista, venha do campo de busca ou da própria lista com foco. true = tratada.
    @discardableResult private func handleListKey(_ key: ProjectsListKey) -> Bool {
        execute(ProjectsKeyboard.command(key, items: items, cursor: cursorID, expandedProject: ui.expandedProject, expandable: !compact))
    }

    private func execute(_ c: ProjectsKeyboard.Command) -> Bool {
        switch c {
        case .none: return false
        case .move(let id):
            ui.cursor = id
            if let path = ProjectsMetrics.projectPath(ofID: id) { ui.selected = path }          // sobre um projeto, a escolha de sempre (⏎ abre o Claude)
        case .toggleProject(let path): if let p = projectAt(path: path) { toggleExpanded(p) }
        case .toggleSection(let project, let kind): toggleSection(kind, project: project)
        case .toggleFolder(let project, let path): withAnimation(.easeOut(duration: 0.12)) { shell.toggleFolder(project: project, path: path) }
        case .openFile(let project, let path): shell.openFile(root: project, relative: path)
        case .openChange(let project, let row): if let p = projectAt(path: project) { openDiff(row, in: p) }
        case .openSessionChange(let project, let row): openSessionChange(project, row)
        case .launchClaude: launchSelected(.claude); ui.listFocused = false
        case .blurList: ui.listFocused = false; shell.focusTerminal()
        }
        return true
    }

    /// Clicar numa linha da lista dá o foco do teclado a ela: as setas, ⏎ e Esc passam a valer sem clicar na busca, e o terminal larga o teclado.
    private func focusList() {
        guard !compact else { return }
        ui.listFocused = true
        NSApp?.keyWindow?.makeFirstResponder(nil)
    }

    private func openDiff(_ row: DiffPresentation.Row, in p: Project) {
        let t = DiffTarget(repo: p.path, path: row.path, untracked: row.untracked)
        shell.openDiff(t)
    }

    private func toggleExpanded(_ p: Project) {
        withAnimation(.easeOut(duration: 0.15)) {
            if ui.expandedProject == p.path { ui.expandedProject = nil }
            else { ui.expandedProject = p.path }          // o resto (retrato, arquivos, sessão) carrega em onChange: vale também quando a barra acompanha um card
        }
    }

    /// O ± N da linha do projeto: liga o filtro "Só mudanças" (abrindo o projeto) ou, se já está ligado, desliga.
    private func toggleOnlyChanges(_ path: String) {
        if ui.expandedProject == path, ui.onlyChanges.contains(path) { ui.onlyChanges.remove(path) } else { shell.showChanges(of: path) }
    }

    /// O que o projeto aberto precisa para mostrar a árvore com as mudanças.
    private func loadExpanded(_ path: String) {
        shell.changes.loadStats(repo: path)
        shell.files.load(root: path)
        refreshSession(path)
    }

    /// Atualiza o que mudou na sessão mais recente do projeto (com limite de frequência, a menos que `force`).
    private func refreshSession(_ repo: String, force: Bool = false) {
        if let found = shell.sessionChanges.latest(inRepo: repo, among: store.sessions) { shell.sessionChanges.refresh(sessionID: found.session.id, force: force) }
    }

    private func refreshOpenSession() {
        if !compact, ui.sessionOpen, let p = ui.expandedProject { refreshSession(p) }
    }

    /// Abre o diff de um arquivo entre o início da sessão e agora.
    private func openSessionChange(_ project: String, _ row: DiffPresentation.Row) {
        guard let found = shell.sessionChanges.latest(inRepo: project, among: store.sessions), let set = shell.sessionChanges.results[found.session.id] else { return }
        let t = DiffTarget(repo: project, path: row.path, untracked: false, range: SnapshotRange(from: set.from, to: set.to, objects: shell.sessionChanges.objectsURL(for: found.session.id).path))
        shell.openDiff(t)
    }

    private func toggleSection(_ kind: ProjectsMetrics.ProjectSection, project: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            switch kind {
            case .changes: ui.changesOpen.toggle()
            case .session:
                ui.sessionOpen.toggle()
                if ui.sessionOpen { refreshSession(project, force: true) }
            case .files:
                ui.filesOpen.toggle()
                if ui.filesOpen { shell.files.load(root: project) }
            }
        }
    }

    @ViewBuilder private func subView(_ s: ProjectsMetrics.SubItem) -> some View {
        switch s {
        case .section(let project, let kind, let title, let open):
            SectionRowView(title: title, open: open, cursor: cursorOn(s)) { focusList(); ui.cursor = s.id; toggleSection(kind, project: project) }
        case .change(let project, let r):
            ChangeRowView(row: r, chosen: (ui.diff?.path == r.path && ui.diff?.repo == project) || cursorOn(s)) {
                focusList(); ui.cursor = s.id
                if let p = catalog.projects.flatMap({ $0.isGroup ? $0.children : [$0] }).first(where: { $0.path == project }) { openDiff(r, in: p) }
            }
        case .sessionChange(let project, let r):
            ChangeRowView(row: r, chosen: (ui.diff?.range != nil && ui.diff?.path == r.path && ui.diff?.repo == project) || cursorOn(s)) {
                focusList(); ui.cursor = s.id; openSessionChange(project, r)
            }
        case .file(let project, let r):
            FileNodeRowView(row: r, chosen: (!r.isFolder && shell.viewer.target == FileTarget(root: project, relative: r.path)) || cursorOn(s), openPath: openFilePath) {
                focusList(); ui.cursor = s.id
                if r.isFolder { withAnimation(.easeOut(duration: 0.12)) { shell.toggleFolder(project: project, path: r.path) } }
                else { shell.openFile(root: project, relative: r.path) }
            } onDoubleTap: { shell.openFile(root: project, relative: r.path, pin: true) }
        case .branch(let project):
            if let b = projectAt(path: project)?.branch {
                HStack(spacing: 8) {
                    Text("⎇ " + b).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(b, forType: .string) } label: {
                        Text("copiar").font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).padding(.horizontal, 4).frame(height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).pointerCursor().accessibilityLabel("Copiar o nome da branch \(b)")
                }
                .padding(.leading, 18).padding(.trailing, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: ProjectsMetrics.noteHeight)
                .help(b)
            }
        case .chip(let project):
            Button { ui.onlyChanges.remove(project) } label: {
                HStack(spacing: 6) {
                    Text("Só mudanças").font(.system(size: Typo.meta, weight: .semibold))
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Color.ink1).padding(.horizontal, 9).frame(height: 20)
                .background(Color.selectedFill, in: Capsule()).overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1)).contentShape(Capsule())
            }
            .buttonStyle(.plain).pointerCursor().accessibilityLabel("Mostrando só as mudanças. Mostrar todos os arquivos")
            .padding(.leading, 14).frame(maxWidth: .infinity, alignment: .leading).frame(height: ProjectsMetrics.sectionHeight)
        case .note(_, _, let text):
            Text(text).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                .padding(.leading, 28).frame(maxWidth: .infinity, alignment: .leading).frame(height: ProjectsMetrics.noteHeight)
        }
    }

    private func cursorOn(_ s: ProjectsMetrics.SubItem) -> Bool { (focused || ui.listFocused) && cursorID == s.id }


    private func refreshChanges() {
        if !compact, let path = ui.expandedProject { shell.changes.loadStats(repo: path); shell.files.load(root: path) }
        refreshOpenSession()
        if ui.diff != nil { shell.changes.reloadDiff() }
    }

    var body: some View {
        VStack(spacing: 8) {
            if showsChips, !shell.terminalList.isEmpty { TerminalChips(shell: shell, current: nil) }
            searchBar
            if let current = pending.first {
                kindCard(current)
            } else if items.isEmpty {
                empty
            } else {
                listArea
            }
            if let status {
                Text(status.text).font(.system(size: Typo.meta)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(status.isError ? Color.bad : .white.opacity(Ink.tertiary)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { catalog.refresh(); if !compact { shell.projectsKeyHandler = { [self] key in handleListKey(key) }; if let p = ui.expandedProject { loadExpanded(p) } } }          // a tela cheia recebe as setas da lista pelo monitor de teclas
        .onChange(of: catalog.gitStatus) { _, _ in refreshChanges() }          // o git mudou: relê o +/− e o diff que está aberto
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(20)); catalog.refreshGit(); refreshOpenSession() } }          // enquanto a lista está à vista
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in drop(providers) }
        .onChange(of: focused) { _, on in store.setFieldFocused(on) }
        .onChange(of: ui.expandedProject) { _, p in if !compact, let p { loadExpanded(p) } }
        .onChange(of: ui.query) { _, _ in ui.selected = nil }          // buscar de novo recomeça a escolha pelo primeiro resultado
        .onDisappear { store.setFieldFocused(false); if !compact { shell.projectsKeyHandler = nil; ui.listFocused = false } }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
            TextField(compact ? "Buscar projeto…" : "Abrir em…", text: $ui.query)          // no app, o mesmo nome do campo do notch
                .textFieldStyle(.plain).font(.system(size: Typo.title)).foregroundStyle(.white)
                .focused($focused)
                
                .onSubmit { handleListKey(.enter) }                     // ⏎: abre o item sob o cursor (mudança, arquivo, seção) ou o Claude na linha escolhida
                .onKeyPress(.downArrow) { handleListKey(.down); return .handled }
                .onKeyPress(.upArrow) { handleListKey(.up); return .handled }
                .onKeyPress(.rightArrow) { query.isEmpty && handleListKey(.right) ? .handled : .ignored }          // com texto na busca, as setas movem o cursor do texto
                .onKeyPress(.leftArrow) { query.isEmpty && handleListKey(.left) ? .handled : .ignored }
                .onKeyPress(keys: [.return]) { press in                                                    // ⌘⏎ terminal, ⌥⏎ Terminal do macOS; ⏎ puro segue para o onSubmit
                    if press.modifiers.contains(.command) { launchSelected(.shell); return .handled }
                    if press.modifiers.contains(.option) { launchSelected(.external); return .handled }
                    return .ignored
                }
                .onExitCommand { if query.isEmpty { store.collapse() } else { query = "" } }
            Button { pickFolders() } label: {
                Image(systemName: "plus").font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor().accessibilityLabel("Adicionar uma pasta (com ou sem .git)")
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(store.isTyping ? Color.white.opacity(0.26) : .white.opacity(0.1), lineWidth: 1))
    }

    private var listArea: some View { flatArea(items) }

    /// Um projeto e o que está dentro dele: o repo aberto vira um bloco só (fundo recuado, cabeçalho fixo no topo da rolagem), para ver onde ele começa e termina.
    private struct Block: Identifiable { let head: ProjectsMetrics.Item; var subs: [ProjectsMetrics.Item]; var id: String { head.id } }

    private func blocks(_ its: [ProjectsMetrics.Item]) -> [Block] {
        var out: [Block] = []
        for item in its {
            if item.isSub, !out.isEmpty { out[out.count - 1].subs.append(item) } else { out.append(Block(head: item, subs: [])) }
        }
        return out
    }

    /// O projeto aberto e a árvore dele: o fundo translúcido dos painéis da tela única (Agora, Azure), não mais um bloco escuro opaco.
    private static let wellColor = UnifiedMetrics.panelFill

    @ViewBuilder private func blockView(_ b: Block) -> some View {
        if b.subs.isEmpty { itemView(b.head) }
        else {
            Section {
                VStack(spacing: 0) { ForEach(b.subs) { itemView($0) } }.padding(.bottom, 6)
                    .background(Self.wellColor, in: UnevenRoundedRectangle(bottomLeadingRadius: Radius.panel, bottomTrailingRadius: Radius.panel))
            } header: {
                itemView(b.head).id(b.head.id)
                    .background(Self.wellColor, in: UnevenRoundedRectangle(topLeadingRadius: Radius.panel, topTrailingRadius: Radius.panel))
            }
        }
    }

    /// O arquivo aberto (a aba à vista) quando é do projeto aberto: o caminho dele e o ramo que o contém ganham o realce.
    private var openFilePath: String? {
        guard !compact, let root = ui.expandedProject, let t = shell.viewer.target, t.root == root, shell.viewerScope == .file else { return nil }
        return t.relative
    }

    private func flatArea(_ its: [ProjectsMetrics.Item]) -> some View {
        let list = LazyVStack(spacing: 0)          // sem cabeçalho fixo: com o fundo translúcido, a árvore apareceria por baixo dele
 { ForEach(blocks(its)) { blockView($0) } }
        let overflows = ProjectsMetrics.listHeight(its) > Self.available(chips: !shell.terminalList.isEmpty, status: status != nil)
        return VStack(spacing: 8) {
            if overflows {
                ScrollViewReader { proxy in
                    ScrollView { list }.scrollIndicators(.hidden)        // a barra do sistema (grossa, sempre à vista) tapava a lista
                        .onChange(of: effectiveSelection) { _, new in
                            if let new, let id = its.first(where: { $0.project?.path == new })?.id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
                        }
                        .onChange(of: ui.cursor) { _, new in if let new { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(new) } } }
                        .onChange(of: ui.expandedProject) { _, new in          // o projeto aberto de fora (↗, ±N, o card escolhido) aparece na lista
                            if let new, let id = its.first(where: { $0.project?.path == new })?.id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id, anchor: .top) } }
                        }
                }
            } else {
                VStack(spacing: 0) { list; Spacer(minLength: 0) }
            }
            hints.frame(maxWidth: .infinity, alignment: .leading).frame(height: compact || ui.listFocused ? ProjectsMetrics.hintHeight : 0)          // no app, os atalhos só com a lista em foco pelo teclado
        }
    }

    /// Rodapé de atalhos. No app, só com o foco na lista (senão um "⌘/ atalhos" que abre a lista completa); no notch, sem menu, sempre à vista.
    /// Nunca corta: quando a largura aperta, saem os pares do fim.
    @ViewBuilder private var hints: some View {
        if !compact && !ui.listFocused {
            Color.clear          // o "⌘/ atalhos" virou o ícone de teclado no rodapé da barra lateral
        } else {
            let pairs: [(String, String)] = compact
                ? [("⏎", "Claude"), ("⌘⏎", "terminal"), ("↑↓", "escolher"), ("⌥⏎", "macOS")]
                : [("⏎", "abrir"), ("→←", "pastas"), ("↑↓", "mover"), ("esc", "terminal")]
            ViewThatFits(in: .horizontal) {
                ForEach((1...pairs.count).reversed(), id: \.self) { n in
                    HStack(spacing: 10) {
                        ForEach(Array(pairs.prefix(n).enumerated()), id: \.offset) { _, p in KeyHint(p.0, p.1) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func itemView(_ item: ProjectsMetrics.Item) -> some View {
        switch item {
        case .single(let p): line(p, indent: false)
        case .kid(let p): line(p, indent: true)
        case .header(let p, let open): header(p, open: open)
        case .toggle(let p, let hidden, let showing): toggleRow(p, hidden: hidden, showing: showing)
        case .sub(let s): subView(s)
        }
    }

    private func line(_ p: Project, indent: Bool) -> some View {
        ProjectLine(project: p, indent: indent,
                    selected: p.path == effectiveSelection && (focused || ui.selected != nil || ui.listFocused),
                    badge: AnyView(badge(p)),
                    terminalOpen: shell.hasTerminal(.shell, in: p.path),
                    git: catalog.gitStatus[p.path], onGit: { if compact { shell.openInApp(project: p.path, section: .changes) } else { focusList(); toggleOnlyChanges(p.path) } }, ci: shell.ci,
                    onApp: compact && p.exists ? { shell.openInApp(project: p.path, section: .files) } : nil,
                    expandable: !compact && p.exists, expanded: ui.expandedProject == p.path, onExpand: { focusList(); toggleExpanded(p) },
                    onShell: { launch(p, .shell) }, onClaude: { launch(p, .claude) }) {
            Button("Abrir o Claude aqui") { launch(p, .claude) }
            Button("Abrir um terminal vazio") { launch(p, .shell) }
            Button("Abrir no Terminal do macOS") { launchExternal(p, .claude) }
            Divider()
            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.path)]) }
            if let b = p.branch { Button("Copiar a branch (\(b))") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(b, forType: .string) } }
            if !indent {                                    // pastas de dentro de um grupo vêm da pasta-mãe: não se mexe nelas aqui
                Button("Mover para o topo") { catalog.moveToTop(p.path) }
                Button("Transformar em grupo") { catalog.setGroup(p.path, true); expanded.insert(p.path) }
                Button("Remover da lista") { catalog.remove(p.path) }
            }
        }
    }

    /// Grupo: um cabeçalho de seção (seta, nome, contagem) com dois ícones para abrir a pasta-mãe. Os repositórios vêm logo abaixo, em linhas planas.
    private func header(_ p: Project, open: Bool) -> some View {
        let repos = p.children.filter { $0.branch != nil }.count
        let count = repos > 0 ? repos : p.children.count
        return GroupHeader(title: "\(p.name) · \(count)", name: p.name, open: open,
                           onToggle: { withAnimation(.easeOut(duration: 0.15)) { if expanded.contains(p.path) { expanded.remove(p.path) } else { expanded.insert(p.path) } } },
                           onShell: { launch(p, .shell) }, onClaude: { launch(p, .claude) }) {
            Button("Abrir o Claude na pasta-mãe") { launch(p, .claude) }
            Button("Abrir um terminal vazio na pasta-mãe") { launch(p, .shell) }
            Divider()
            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.path)]) }
            Button("Mover para o topo") { catalog.moveToTop(p.path) }
            Button("Transformar em projeto") { catalog.setGroup(p.path, false) }
            Button("Remover da lista") { catalog.remove(p.path) }
        }
    }

    private func toggleRow(_ p: Project, hidden: Int, showing: Bool) -> some View {
        Button { if showNonGit.contains(p.path) { showNonGit.remove(p.path) } else { showNonGit.insert(p.path) } } label: {
            Text(showing ? "ocultar pastas sem git" : "\(hidden) pastas sem git")
                .font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18).frame(height: ProjectsMetrics.toggleHeight).contentShape(Rectangle())
        }.buttonStyle(.plain).pointerCursor()
    }

    /// Selo do terminal desta pasta: "aberto" (ou "2 abertos") e, se o último saiu, "saiu" com o código (vermelho se falhou).
    @ViewBuilder private func badge(_ p: Project) -> some View {
        if shell.hasTerminal(in: p.path) {
            // "rodando" muda sem avisar (o comando termina sozinho): relê o estado a cada segundo, só neste selo.
            TimelineView(.periodic(from: .now, by: 1)) { _ in badgeBody(p) }
        } else { badgeBody(p) }
    }
    @ViewBuilder private func badgeBody(_ p: Project) -> some View {
        switch shell.badge(in: p.path) {
        case .none: EmptyView()
        case .claude(let st): ClaudeStateStar(state: st, size: 13)
        case .running(let n): badgeLabel(n > 1 ? "\(n) rodando" : "rodando", color: .ok)
        case .open(let n): badgeLabel(n > 1 ? "\(n) abertos" : "aberto", color: .white.opacity(0.55))
        case .exited(let code): badgeLabel(code == 0 || code == nil ? "saiu" : "saiu · \(code!)", color: code == 0 || code == nil ? .white.opacity(0.5) : .bad)
        }
    }
    private func badgeLabel(_ text: String, color: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 5, height: 5); Text(text) }
            .font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(color).lineLimit(1)
            .accessibilityLabel("terminal \(text)")
    }

    /// Pergunta "projeto ou grupo" para a pasta escolhida; a sugestão já vem marcada.
    private func kindCard(_ f: PendingFolder) -> some View {
        let name = (f.path as NSString).lastPathComponent
        func option(_ title: String, _ hint: String, group: Bool) -> some View {
            Button { pending[0].asGroup = group } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white)
                    Text(hint).font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary)).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(9).contentShape(Rectangle())
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(f.asGroup == group ? Color.claude : .white.opacity(0.18), lineWidth: 1))
                .background(f.asGroup == group ? Color.claude.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Radius.card))
            }.buttonStyle(.plain).pointerCursor()
        }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Adicionar \u{201C}\(name)\u{201D}").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white)
                Text((f.path as NSString).abbreviatingWithTildeInPath).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            }
            HStack(spacing: 6) {
                option("Projeto", "uma linha só, com terminal e Claude", group: false)
                option("Grupo", "lista as pastas de dentro ao clicar", group: true)
            }
            HStack(spacing: 8) {
                Spacer()
                TextActionButton(title: "Cancelar", prominent: false) { pending.removeFirst() }
                TextActionButton(title: "Adicionar", prominent: true) { catalog.add(f.path, asGroup: f.asGroup); pending.removeFirst() }
            }
        }
        .padding(12).frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    /// Pastas novas entram na fila de perguntas; as que já estão na lista são ignoradas.
    private func ask(_ paths: [String]) {
        for raw in paths {
            let path = (raw as NSString).standardizingPath
            if catalog.contains(path) || pending.contains(where: { $0.path == path }) { continue }
            pending.append(PendingFolder(path: path, asGroup: ProjectKind.suggestsGroup(path)))
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text(catalog.projects.isEmpty ? "Nenhum projeto no notch" : "Nada com \"\(query)\"").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary))
            Text(catalog.projects.isEmpty ? "Adicione as pastas que você quer ter à mão. Pode arrastar para cá." : "Tente outra parte do nome ou da branch.")
                .font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).multilineTextAlignment(.center)
            if catalog.projects.isEmpty { TextActionButton(title: "Adicionar pasta…", prominent: true) { pickFolders() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Escolher uma ou mais pastas para a lista (não precisam ser repositórios).
    private func pickFolders() {
        FolderPicker.choose(prompt: "Adicionar", message: "Escolha as pastas para deixar na aba Projetos") { urls in ask(urls.map(\.path)) }
    }

    /// Pastas arrastadas do Finder; arquivos soltos são ignorados.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { ask([url.path]) } }
            }
        }
        return true
    }

    /// Terminal ou Claude dentro da pílula. Pasta que sumiu avisa em vez de abrir.
    private func launch(_ p: Project, _ mode: ProjectOpener.Mode) {
        guard FileManager.default.fileExists(atPath: p.path) else { status = .init(text: "a pasta de \(p.name) não existe mais", isError: true); return }
        shell.openTerminal(mode == .claude ? .claude : .shell, in: p.path, forceNew: true)      // cada clique abre um terminal novo (dá para ter dois Claude na mesma pasta)
    }

    /// O terminal do macOS (Terminal.app ou iTerm2), como antes: continua no menu de contexto.
    private func launchExternal(_ p: Project, _ mode: ProjectOpener.Mode) {
        Task { let r = await opener.open(p, mode); status = .init(text: r.text, isError: r.isError); try? await Task.sleep(for: .seconds(3)); status = nil }
    }
}

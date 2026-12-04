import SwiftUI

/// O app: uma tela só, com a moldura na barra lateral (como no Zen). À esquerda a barra: os botões da janela, o resumo ("N sessões", histórico, ajustes),
/// a lista de sessões (terminais e conversas) e os projetos; no centro o terminal, a conversa, o diff ou o arquivo. Escondida a barra (⌘B), o conteúdo
/// ocupa tudo e os botões da janela só aparecem com o mouse no canto superior esquerdo. Mora na janela de aplicativo (sem faixa de título).

struct FullscreenView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var shell: ShellState
    @ObservedObject var music: MusicStore
    @Environment(\.layout) private var layout
    @ObservedObject private var prefs = Preferences.shared
    @State private var dragStart: Double?        // largura no começo do arraste (a largura salva só muda ao soltar)
    @State private var liveWidth: Double?

    @State private var windowWidth: CGFloat = 1_200
    @State private var sessionsHeight: CGFloat = 0
    @ObservedObject private var field = HoverField.shared

    /// A altura da faixa do topo (a linha dos botões da janela).
    private var topInset: CGFloat { WindowChrome.barHeight }
    private static let sessionsMax: CGFloat = 330

    private var cards: [FullscreenAgents.Card] { FullscreenAgents.cards(sessions: store.ordered, terminals: shell.terminalList) }
    private var selection: FullscreenAgents.Selection? { FullscreenAgents.resolve(shell.fullscreenSelection, cards: cards, currentTerminal: shell.terminal) }
    private var historyItems: [ConversationSummary] { shell.recentConversations(live: store.sessions) }
    private var detail: FullscreenAgents.Detail { FullscreenAgents.detail(for: selection, cards: cards, preferConversation: shell.preferConversation, history: historyItems) }
    private var detailTerminal: TerminalSession? { if case .terminal(let t) = detail { return t }; return nil }
    private var showSidebar: Bool { WindowChrome.sidebarShown(open: shell.sidebarOpen, windowWidth: windowWidth) }
    /// A barra compacta, à mostra por causa do mouse na borda esquerda.
    private var showFloating: Bool { !showSidebar && shell.sidebarRevealed }
    /// Os projetos da lista (os de dentro de um grupo contam), para achar a que projeto um card pertence.
    private var projectRoots: [String] { (shell.projects?.projects ?? []).flatMap { $0.isGroup ? $0.children : [$0] }.map(\.path) }

    var body: some View {
        HStack(spacing: 0) {
            if showSidebar {
                sidebar.frame(width: columnWidth, alignment: .leading).clipped()          // nada na barra passa da largura dela (sobra é cortada à direita, não desloca tudo)
                resizer
            }
            mainColumn
        }
        .overlay(alignment: .topLeading) { if showFloating { floatingSidebar.transition(.move(edge: .leading).combined(with: .opacity)) } }
        .animation(.easeOut(duration: 0.16), value: showFloating)
        .onChange(of: field.mouse) { _, _ in updateReveal() }
        .onChange(of: showSidebar) { _, docked in if docked { shell.sidebarRevealed = false } }
        .overlay { if shell.switcherOpen { SwitcherView(store: store, shell: shell) } }
        .overlay { if shell.quickOpenOpen, let root = shell.quickOpenRoot { QuickOpenView(shell: shell, files: shell.files, root: root) } }
        .overlay(alignment: .topLeading) { if shell.historyDrawerOpen { HistoryDrawer(store: store, shell: shell).padding(.top, topInset).padding(.leading, showSidebar ? columnWidth : 0).transition(.move(edge: .leading).combined(with: .opacity)) } }
        .animation(.easeOut(duration: 0.16), value: shell.historyDrawerOpen)
        .background(GeometryReader { g in Color.clear.onAppear { windowWidth = g.size.width }.onChange(of: g.size.width) { _, w in windowWidth = w } })
        .onChange(of: terminalToShow) { _, t in if let t, shell.terminal !== t { shell.showTerminal(t) } }
        .onChange(of: selection) { _, _ in followSelection() }
        .onChange(of: store.sessions) { _, s in shell.sessionTitles.refresh(s) }          // o nome da conversa: lê o título que o Claude grava (e a primeira mensagem, antes dele)
        .task { shell.sessionTitles.refresh(store.sessions) }
        .onChange(of: shell.sidebarOpen) { _, _ in followSelection() }
        .onAppear { if let t = terminalToShow, shell.terminal !== t { shell.showTerminal(t) } }
    }

    /// O terminal que a seleção pede. O resto do app (atalhos, barra de baixo) olha para `shell.terminal`.
    private var terminalToShow: TerminalSession? { if case .terminal(let t) = detail { return t }; return nil }

    /// A barra lateral acompanha o card escolhido SEM abrir nem fechar nada (ADR 2026-10-28): o projeto dele ganha o destaque na lista.
    /// Abrir um projeto é sempre uma ação sua. Sem projeto conhecido, fica como está.
    private func followSelection() {
        guard shell.sidebarOpen, let card = cards.first(where: { $0.selection == selection }),
              let path = FullscreenAgents.projectPath(of: card, among: projectRoots) else { return }
        shell.projectsUI.selected = path
    }

    // MARK: barra lateral (a moldura da janela)

    /// Encostar o mouse na borda esquerda abre a barra compacta; sair dela (com folga) a fecha. Fixa, não há o que abrir.
    private func updateReveal() {
        guard !showSidebar else { if shell.sidebarRevealed { shell.sidebarRevealed = false }; return }
        let x = field.mouseHost == 1 ? field.mouse?.x : nil
        let next = WindowChrome.revealed(current: shell.sidebarRevealed, mouseX: x, sidebarWidth: CGFloat(columnWidth))
        if next != shell.sidebarRevealed { shell.sidebarRevealed = next }
    }

    private func sidebarBody(floating: Bool) -> some View {
        VStack(spacing: 0) {
            // 1 · a linha dos botões da janela (o macOS os põe aqui; a barra só reserva o lugar) e o botão que esconde a barra
            HStack(spacing: 8) {
                Color.clear.frame(width: WindowChrome.lightsReserve, height: WindowChrome.barHeight)
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(WindowDragArea())          // arrastar a janela
                // Flutuante: "Fixar" (a barra passa a ficar sempre à vista). Fixa: "Esconder" (modo compacto, como no Zen).
                IconButton(symbol: floating ? "pin" : "sidebar.left", tint: .white.opacity(0.75), label: floating ? "Fixar a barra lateral (⌘B)" : "Esconder a barra lateral: modo compacto (⌘B)") { withAnimation(.easeOut(duration: 0.15)) { shell.toggleSidebar() } }
            }
            .frame(height: WindowChrome.barHeight).padding(.trailing, 6)
            // 2 · Agora: as sessões e os terminais, no painel da tela única do notch, com os contadores que filtram
            sessionsSection
            // 3 · os projetos, com Mudanças, Sessão e Arquivos
            if let catalog = shell.projects, let opener = shell.opener {
                ProjectsPanel(catalog: catalog, store: store, opener: opener, shell: shell, showsChips: false, compact: false)
                    .padding(.horizontal, 10).padding(.bottom, 6)
            } else { Spacer(minLength: 0) }
            // 4 · o rodapé: histórico, atalhos e ajustes, planos
            HStack(spacing: 2) {
                IconButton(symbol: "clock.arrow.circlepath", tint: shell.historyDrawerOpen ? .white : .white.opacity(0.75), label: "Histórico de conversas (⌘H)", flat: true) { shell.toggleHistoryDrawer() }
                IconButton(symbol: "keyboard", tint: .white.opacity(0.75), label: "Atalhos de teclado (⌘/)", flat: true) {
                    SettingsPageRequest.shared.page = .shortcuts; SettingsWindowController.shared.show(prefs: .shared, store: store)
                }
                Spacer(minLength: 4)
                SettingsGearButton(store: store, flat: true)
            }
            .padding(.horizontal, 10).padding(.bottom, 8)
        }
    }

    private var sidebar: some View { sidebarBody(floating: false).background(Color.black.opacity(0.28)) }

    /// A barra compacta, flutuando sobre o conteúdo: solta da borda, com cantos redondos, fundo translúcido e sombra (como no Zen).
    private var floatingSidebar: some View {
        sidebarBody(floating: true)
            .frame(width: columnWidth, alignment: .leading)
            .background(.regularMaterial)
            .background(Color.black.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: Radius.panel).stroke(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, x: 4, y: 6)
            .padding(WindowChrome.floatMargin)
    }

    /// O nome da sessão ou do terminal à vista, no topo do conteúdo: com a barra escondida é a única pista de qual é.
    private var currentName: (title: String, project: String?, card: FullscreenAgents.Card?) {
        guard let card = cards.first(where: { $0.selection == selection }) else { return ("", nil, nil) }
        if let s = card.session { return (shell.sessionTitles.titles[s.id] ?? s.project, shell.sessionTitles.titles[s.id] == nil ? nil : s.project, card) }
        if let t = card.terminal { return (shell.displayName(t), nil, card) }
        return ("", nil, nil)
    }

    private var mainColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                let name = currentName
                if let card = name.card, let session = card.session {
                    ClaudeStateStar(state: FullscreenAgents.starState(for: FullscreenAgents.phase(of: session), agentPhase: store.livePhase(session)), size: 14)
                }
                Text(name.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
                if let project = name.project { Text(project).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1).fixedSize() }          // o projeto em texto: pasta e branch ficam no rodapé
                Spacer(minLength: 12)
            }
            .padding(.leading, 14).padding(.trailing, 14)
            .frame(height: WindowChrome.barHeight)          // o topo fino: a música foi para o rodapé, como no notch
            .background(WindowDragArea().opacity(0.001))          // com a barra escondida não há outra faixa para arrastar a janela
            .zIndex(2)
            content.padding(.horizontal, 10).padding(.bottom, 6).frame(maxHeight: .infinity)
            statusBar
        }
    }

    // MARK: contadores

    /// O filtro que vale: se o último card do estado sumiu, o filtro não prende a faixa vazia.
    private var activeFilter: FullscreenAgents.StateFilter? {
        guard let f = shell.stripFilter, (FullscreenAgents.counts(cards)[f] ?? 0) > 0 else { return nil }
        return f
    }

    private func counterButton(_ f: FullscreenAgents.StateFilter, _ n: Int) -> some View {
        let on = activeFilter == f
        let (symbol, tint): (String, Color) = {
            switch f { case .needsYou: return ("exclamationmark.triangle.fill", .claude); case .running: return ("circle.fill", .info); case .finished: return ("checkmark", .alertGreen) }
        }()
        return Button { withAnimation(.easeOut(duration: 0.15)) { shell.stripFilter = on ? nil : f } } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(tint)
                Text("\(n)").lineLimit(1)          // só o número: o nome do estado vai na etiqueta de acessibilidade (a barra é estreita)
            }
            .font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(on ? .white : .white.opacity(Ink.secondary))
            .padding(.horizontal, 8).frame(height: 20)
            .background(on ? Color.white.opacity(0.18) : Color.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().stroke(on ? .white.opacity(0.5) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).pointerCursor()
        .accessibilityLabel("\(n) \(f.title(count: n))").accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: sessões na barra lateral

    @ViewBuilder private var sessionsSection: some View {
        let counts = FullscreenAgents.counts(cards)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Agora").font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink2)          // o título do painel da tela única
                Spacer(minLength: 4)
                ForEach(FullscreenAgents.StateFilter.allCases, id: \.self) { f in
                    if let n = counts[f], n > 0 { counterButton(f, n) }
                }
            }
            .padding(.horizontal, 6).frame(height: UnifiedMetrics.panelTitle)
            // O relógio da idade: a lista se refaz a cada 30 s para o card esmaecer (15 min) e sair (30 min) sem ninguém mexer.
            TimelineView(.periodic(from: .now, by: 30)) { ctx in sessionList(now: ctx.date, chosen: selection) }
        }
        .padding(UnifiedMetrics.panelPad)
        .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    private func sessionList(now: Date, chosen: FullscreenAgents.Selection?) -> some View {
        let list = FullscreenAgents.stripCards(cards, filter: activeFilter, selected: chosen, now: now)
        return GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: UnifiedMetrics.rowGap) {
                        ForEach(list) { card in
                            cardView(card, selected: card.selection == chosen).clipShape(RoundedRectangle(cornerRadius: Radius.card))
                                .opacity(FullscreenAgents.age(of: card, now: now) == .faded ? 0.55 : 1).id(card.id)          // o conteúdo nunca passa da borda do card; as antigas esmaecem
                        }
                        if list.isEmpty {
                            Text(activeFilter == nil ? "Nada rodando agora" : "Nada com esse filtro.")
                                .font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).padding(.leading, 6)
                                .frame(maxWidth: .infinity, alignment: .leading).frame(height: UnifiedMetrics.emptyRow)
                        }
                    }
                    .frame(width: g.size.width)          // a lista nunca passa da largura da barra (um card largo não empurra os outros)
                    .background(GeometryReader { c in Color.clear.onAppear { sessionsHeight = c.size.height }.onChange(of: c.size.height) { _, h in sessionsHeight = h } })
                }
                .onChange(of: chosen) { _, new in          // o card escolhido nunca fica fora da vista
                    guard let new else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(new, anchor: .center) }
                }
            }
            .environment(\.hoverClip, g.frame(in: .named(HoverField.space)))
        }
        .frame(height: min(max(sessionsHeight, UnifiedMetrics.emptyRow), Self.sessionsMax))
    }

    /// Uma linha do painel Agora, a mesma do notch: sem cartão; a escolhida ganha o fundo de seleção (sem moldura). A sessão de fora leva a etiqueta "de fora".
    @ViewBuilder private func cardView(_ card: FullscreenAgents.Card, selected: Bool) -> some View {
        let outside = FullscreenAgents.kind(of: card) == .outside
        Group {
            if let session = card.session {
                SessionRow(session: session, store: store, outside: outside, title: shell.sessionTitles.titles[session.id], terminal: card.terminal, flat: true)          // o clique passa por store.open → o roteador escolhe terminal ou conversa
            } else if let t = card.terminal {
                TerminalCardRow(shell: shell, terminal: t, selected: selected) { shell.fullscreenSelection = card.selection; shell.showTerminal(t) }
            }
        }
        .background(selected ? Color.selectedFill : .clear, in: RoundedRectangle(cornerRadius: Radius.card))
    }

    @ViewBuilder private var usage: some View {
        if let u = store.usage, let now = store.fiveHourNow {
            VStack(alignment: .trailing, spacing: 2) {
                UsageMeter(title: "Janela de 5 horas", label: "5h", value: now, resetsAt: u.upcomingFiveHourReset(now: store.clock), now: store.clock)
                if let week = store.sevenDayNow {
                    UsageMeter(title: "Limite semanal (7 dias)", label: "7d", value: week, resetsAt: u.upcomingSevenDayReset(now: store.clock), now: store.clock, tipOffset: 19)
                }
            }
            .frame(width: 170)
        }
    }

    // MARK: corpo

    private var columnWidth: Double { liveWidth ?? prefs.settings.fullscreenColumnWidth }

    /// A divisória: arrastar muda a largura da coluna (e o terminal ocupa o resto). A largura vale ao soltar e fica salva nos ajustes.
    private var resizer: some View {
        Color.clear.frame(width: 14)
            .overlay(Rectangle().fill(.white.opacity(liveWidth == nil ? 0.08 : 0.35)).frame(width: 2).clipShape(Capsule()).padding(.vertical, 6))
            .contentShape(Rectangle())
            .resizeCursor()
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let start = dragStart ?? prefs.settings.fullscreenColumnWidth
                    dragStart = start
                    liveWidth = FullscreenColumn.clamp(start + g.translation.width)
                }
                .onEnded { _ in
                    if let w = liveWidth { prefs.settings.fullscreenColumnWidth = w }
                    liveWidth = nil; dragStart = nil
                })
            .accessibilityLabel("Redimensionar a coluna")
    }

    @ViewBuilder private var content: some View {
        ProjectsDetailPane(shell: shell, ui: shell.projectsUI, tabs: shell.tabs, changes: shell.changes) { agentsDetail }
    }

    /// O detalhe da sessão escolhida na aba Agentes: o terminal (sessão do Filchr) ou a conversa (sessão de fora).
    @ViewBuilder private var agentsDetail: some View {
        switch detail {
        case .terminal(let t): terminalView(t)
        case .conversation(let s):
            ConversationView(store: store, session: s, notch: NotchMetrics(width: 0, height: 0), embedded: true)
                .id(s.id)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.07), lineWidth: 1))      // a mesma moldura do terminal
        case .history(let c):
            ConversationView(store: store, session: c.asSession, notch: NotchMetrics(width: 0, height: 0), embedded: true, onResume: { shell.resume(c) })
                .id(c.id)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.07), lineWidth: 1))
        case .none: startHere
        }
    }

    private func terminalView(_ t: TerminalSession) -> some View {
        TerminalHost(session: t) { store.setFieldFocused($0); if $0 { shell.projectsUI.listFocused = false } }          // o terminal com o foco: as setas voltam a ser dele
                .id(t.id)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .overlay(alignment: .top) { TerminalStateStripe(shell: shell, store: store, session: t) }
                .overlay(alignment: .topTrailing) { if shell.findOpen { FindBar(shell: shell, session: t) } }
                .overlay(alignment: .bottom) { if let tt = shell.fontToast { FontToast(text: tt) } }
                .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.07), lineWidth: 1))      // o foco é o cursor, não uma moldura
    }

    /// O projeto em que os botões do estado vazio abrem: o aberto na barra lateral, o marcado, ou o primeiro da lista.
    private var startProject: (path: String, name: String)? {
        let catalog = shell.projects?.projects ?? []
        let path = shell.projectsUI.expandedProject ?? shell.projectsUI.selected ?? catalog.first?.path
        guard let path else { return nil }
        return (path, catalog.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent)
    }

    /// Sem sessão à vista: o centro vira o lugar de começar, com o projeto já escolhido.
    @ViewBuilder private var startHere: some View {
        if let p = startProject {
            VStack(spacing: 10) {
                Text("Comece uma sessão").font(.system(size: Typo.screen, weight: .semibold)).foregroundStyle(Color.ink1)
                (Text("Em ") + Text(p.name).foregroundStyle(Color.ink1).fontWeight(.semibold) + Text(shell.sidebarOpen ? ", o projeto marcado ao lado." : "."))
                    .font(.system(size: Typo.body)).foregroundStyle(Color.ink2)
                HStack(spacing: 8) {
                    StartButton(title: "Abrir o Claude", keys: "⏎", primary: true) { shell.openTerminal(.claude, in: p.path, forceNew: true) }
                    StartButton(title: "Terminal", keys: "⌘⏎", primary: false) { shell.openTerminal(.shell, in: p.path, forceNew: true) }
                }
                .padding(.top, 4)
                Text("Um Claude aberto fora do Filchr também aparece aqui.").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.card))
        } else {
            empty("Adicione um projeto", "Use o + na barra lateral (⌘B) para escolher uma pasta. Um Claude aberto fora do Filchr também aparece aqui.")
        }
    }

    private func empty(_ title: String, _ hint: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: Typo.screen, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary))
            Text(hint).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    // MARK: barra de baixo

    private var statusBar: some View {
        FullscreenStatusBar(shell: shell, store: store, music: music, session: detailTerminal)
            .frame(height: 26)
    }
}

/// Repositório, branch, pasta e o estado do Claude do terminal que está na tela, o uso e a música (como no rodapé do notch).
struct FullscreenStatusBar: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var store: SessionStore
    @ObservedObject var music: MusicStore
    let session: TerminalSession?
    @State private var branch: String?

    var body: some View {
        HStack(spacing: 14) {
            if let t = session {
                Text((t.directory as NSString).lastPathComponent).foregroundStyle(Color.ink2)
                if let branch { Text("⎇ " + branch).lineLimit(1).truncationMode(.middle) }
                Text((t.directory as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            if let t = session, let st = shell.claudeState(of: t) { Text("Claude · \(st.label)") }
            if store.showsUsageFootnote { UsageFootnoteView(store: store) }
            if music.hasMusic, let now = music.nowPlaying { StatusMusic(music: music, now: now) }
        }
        .font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
        .padding(.horizontal, 18)
        .background(Color.white.opacity(0.04))
        .task(id: session?.id) {
            guard let dir = session?.directory else { branch = nil; return }
            branch = await Task.detached { GitBranch.read(repo: URL(fileURLWithPath: dir)) }.value
        }
    }
}


/// A música no rodapé do app, igual à do notch: capa pequena, faixa · artista, ▶ e ⏭. A letra fica no notch.
struct StatusMusic: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let img = music.artwork?.image { Image(nsImage: img).resizable().scaledToFill() } else { Color.white.opacity(0.12) }
            }
            .frame(width: 14, height: 14).clipShape(RoundedRectangle(cornerRadius: 3))
            (Text(now.track.title).foregroundStyle(Color.ink2) + Text(" · " + now.track.artist).foregroundStyle(Color.ink3))
                .lineLimit(1).truncationMode(.tail).frame(maxWidth: 220, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            HoverGlyphButton(symbol: now.isPlaying ? "pause.fill" : "play.fill", size: 9, frame: 18, label: now.isPlaying ? "Pausar" : "Tocar") { music.playPause() }
            HoverGlyphButton(symbol: "forward.fill", size: 9, frame: 18, label: "Próxima") { music.next() }
        }
    }
}

/// Regras da largura da coluna na tela cheia (puras, para testar).
enum FullscreenColumn {
    static func clamp(_ width: Double) -> Double {
        min(max(width, LayoutSettings.fullscreenColumnRange.lowerBound), LayoutSettings.fullscreenColumnRange.upperBound)
    }
}


/// As regras puras do split entre o terminal e o painel de arquivo ou diff: lado a lado, ou empilhado quando a coluna fica estreita.
enum DetailSplit {
    enum Axis: Equatable { case side, stack }
    static let stackBelow: CGFloat = 760          // coluna mais estreita que isto empilha (cada painel precisa de ~360 pt para ser legível)
    static let minPane: CGFloat = 240
    static let fractionRange = 0.25...0.75        // quanto da coluna o painel de arquivo ocupa
    static let defaultFraction = 0.5

    static func axis(width: CGFloat) -> Axis { width < stackBelow ? .stack : .side }
    static func clamp(_ fraction: Double) -> Double { min(max(fraction, fractionRange.lowerBound), fractionRange.upperBound) }

    /// O tamanho do painel de arquivo no eixo do split; o terminal fica com o resto e nenhum dos dois passa abaixo do mínimo.
    static func secondarySize(total: CGFloat, fraction: Double) -> CGFloat {
        guard total > minPane * 2 else { return max(total / 2, 0) }
        return min(max(total * CGFloat(clamp(fraction)), minPane), total - minPane)
    }
}

/// O que ocupa a direita da aba Projetos: o terminal (sempre à vista) e, ao lado ou embaixo, o diff de um arquivo ou o arquivo aberto (editável).
/// O terminal fica no mesmo lugar da hierarquia com ou sem o painel, então abrir e fechar arquivos não o recria.
private struct ProjectsDetailPane<Terminal: View>: View {
    let shell: ShellState
    @ObservedObject var ui: ProjectsUIState
    @ObservedObject var tabs: ViewerTabs
    @ObservedObject var changes: ChangesStore
    @ViewBuilder let terminal: () -> Terminal
    @AppStorage("filchr.editorFraction") private var storedFraction = DetailSplit.defaultFraction
    @State private var liveFraction: Double?
    @State private var dragStart: Double?

    private var hasSecondary: Bool { !shell.editorHidden && (ui.diff != nil || !tabs.isEmpty) }
    private var fraction: Double { DetailSplit.clamp(liveFraction ?? storedFraction) }

    var body: some View {
        GeometryReader { g in
            let axis = DetailSplit.axis(width: g.size.width)
            let total = axis == .side ? g.size.width : g.size.height
            let size = DetailSplit.secondarySize(total: total, fraction: fraction)
            let layout = axis == .side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))          // AnyLayout: trocar o eixo não recria o terminal
            layout {
                terminal().frame(maxWidth: .infinity, maxHeight: .infinity)
                if hasSecondary {
                    divider(axis: axis, total: total)
                    secondary
                        .frame(width: axis == .side ? size : nil, height: axis == .stack ? size : nil)
                        .frame(maxWidth: axis == .side ? nil : .infinity, maxHeight: axis == .stack ? nil : .infinity)
                }
            }
        }
    }

    @ViewBuilder private var secondary: some View {
        if let t = ui.diff {
            VStack(spacing: 8) {
                if t.range == nil { HStack { Spacer(minLength: 0); viewToggle(root: t.repo, relative: t.path, diffShowing: true) } }
                DiffView(store: changes, target: t, backLabel: "Fechar o diff (Esc)", onBack: { shell.closeViewer() },
                         review: ReviewSessions.shared.session(for: t.repo, sessions: shell.sessionsProvider, titleFor: { shell.sessionTitles.title(for: $0) }))
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.card))
        } else if let tab = tabs.active {
            // Uma caixa só: as abas em cima; embaixo a faixa do caminho, com Arquivo | Diff e Salvar quando fazem sentido; depois o texto, encostado.
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    tabBar
                    Spacer(minLength: 0)
                    IconButton(symbol: "xmark", tint: .white.opacity(0.75), label: "Fechar o painel de arquivo (Esc)", flat: true) { shell.closeViewer() }
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                HStack(spacing: 8) {
                    if let t = tab.store.target { FileCrumb(root: t.root, relative: t.relative) }
                    Spacer(minLength: 6)
                    if let t = tab.store.target { viewToggle(root: t.root, relative: t.relative, diffShowing: false) }
                    FileSaveButton(viewer: tab.store)
                }
                .padding(.horizontal, 12).frame(height: 30)
                FileView(viewer: tab.store, onClose: { shell.closeViewer() }, onFocusChange: { if $0 { shell.projectsUI.listFocused = false } }, showsHeader: false)
                    .id(tab.id)          // cada aba tem o próprio campo de texto (e o próprio desfazer)
            }
            .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
            .clipShape(RoundedRectangle(cornerRadius: Radius.panel))
        }
    }

    /// Arquivo | Diff: só em arquivo com mudança no git. Substitui a aba de Mudanças (ADR 2026-10-28): o diff abre no mesmo painel do arquivo.
    @ViewBuilder private func viewToggle(root: String, relative: String, diffShowing: Bool) -> some View {
        if let change = shell.projects?.gitStatus[root]?.changes.first(where: { $0.path == relative }) {
            HStack(spacing: 2) {
                toggleButton("Arquivo", on: !diffShowing) { if diffShowing { shell.closeViewer() } }
                toggleButton("Diff", on: diffShowing) { if !diffShowing { shell.openDiff(DiffTarget(repo: root, path: relative, untracked: change.code == "?")) } }
            }
            .padding(2).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.control))
        }
    }

    private func toggleButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: Typo.meta, weight: on ? .semibold : .regular)).foregroundStyle(on ? Color.ink1 : Color.ink3)          // plano: o branco cheio fica só para o Salvar com alteração
                .padding(.horizontal, 9).frame(height: 20).background(on ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Radius.control)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerCursor().accessibilityAddTraits(on ? .isSelected : [])
    }

    /// As abas dos arquivos abertos. Em itálico, a aba de prévia (o próximo clique simples a reaproveita); clique duplo ou editar a fixa.
    private var tabBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) { ForEach(tabs.tabs) { tabChip($0) } }
        }
        .scrollIndicators(.hidden)
    }

    private func tabChip(_ tab: ViewerTabs.Tab) -> some View {
        let on = tab.id == tabs.activeID, dirty = tab.store.isDirty
        return HStack(spacing: 6) {
            FileIcon(name: tab.store.target?.name ?? "")
            Text(tab.store.target?.name ?? "…").font(.system(size: Typo.body)).italic(!tab.pinned)          // fonte normal com o ícone do tipo; itálico = aba de prévia
                .foregroundStyle(.white.opacity(on ? 1 : Ink.secondary)).lineLimit(1)
            Button { tabs.requestClose(tab.id) } label: {
                Group {
                    if dirty { Circle().fill(Color.warn).frame(width: 6, height: 6) }
                    else { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(on ? 0.7 : 0.4)) }
                }
                .frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
            .accessibilityLabel("Fechar \(tab.store.target?.name ?? "a aba")" + (dirty ? ", com alterações não salvas" : ""))
        }
        .padding(.horizontal, 8).frame(height: 24)
        .background(on ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { tabs.pin(tab.id) }
        .onTapGesture { tabs.activate(tab.id) }
        .help(tab.store.target?.relative ?? "")
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A divisória: arrastar muda quanto da coluna o painel de arquivo ocupa. A fração vale ao soltar e fica guardada.
    private func divider(axis: DetailSplit.Axis, total: CGFloat) -> some View {
        let line = Rectangle().fill(.white.opacity(liveFraction == nil ? 0.08 : 0.35)).clipShape(Capsule())
        return Color.clear
            .frame(width: axis == .side ? 12 : nil, height: axis == .stack ? 12 : nil)
            .overlay(line.frame(width: axis == .side ? 2 : nil, height: axis == .stack ? 2 : nil).padding(axis == .side ? .vertical : .horizontal, 6))
            .contentShape(Rectangle())
            .modifier(SplitCursor(vertical: axis == .stack))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let start = dragStart ?? DetailSplit.clamp(storedFraction)
                    dragStart = start
                    let delta = axis == .side ? g.translation.width : g.translation.height
                    liveFraction = DetailSplit.clamp(start - Double(delta / max(total, 1)))          // arrastar para a esquerda (ou para cima) aumenta o arquivo
                }
                .onEnded { _ in
                    if let f = liveFraction { storedFraction = f }
                    liveFraction = nil; dragStart = nil
                })
            .accessibilityLabel("Redimensionar o painel do arquivo")
    }
}

/// O caminho do arquivo aberto, em cinza: o projeto › as pastas › o arquivo (o nome mais claro). Corta pelo começo quando aperta.
struct FileCrumb: View {
    let root: String
    let relative: String
    var body: some View {
        let parts: [String] = [(root as NSString).lastPathComponent] + relative.split(separator: "/").map(String.init)
        return crumb(parts).font(.system(size: Typo.meta)).lineLimit(1).truncationMode(.head)
    }

    private func crumb(_ parts: [String]) -> Text {
        var out = Text("")
        for p in parts.dropLast() {
            let piece: Text = Text(p).foregroundStyle(Color.ink3)
            let sep: Text = Text("  ›  ").foregroundStyle(Color.white.opacity(0.25))
            out = out + piece + sep
        }
        let last: Text = Text(parts.last ?? "").fontWeight(.medium).foregroundStyle(Color.ink2)
        return out + last
    }
}

/// O cursor da divisória do split: de lado para os lados, empilhado para cima e para baixo.
private struct SplitCursor: ViewModifier {
    let vertical: Bool
    func body(content: Content) -> some View {
        if vertical { content.resizeVerticalCursor() } else { content.resizeCursor() }
    }
}

/// Botão do estado vazio: o principal é branco cheio; o outro, neutro. A tecla aparece ao lado do nome.
struct StartButton: View {
    let title: String
    let keys: String
    let primary: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: Typo.body, weight: .semibold))
                if !keys.isEmpty { Text(keys).font(.system(size: Typo.meta)).opacity(0.6) }
            }
            .foregroundStyle(primary ? Color.black : Color.ink1)
            .padding(.horizontal, 12).frame(height: 28)
            .background(primary ? Color.white : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerCursor()
    }
}

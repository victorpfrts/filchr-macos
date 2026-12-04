import SwiftUI

/// FILCHR_SLOWMO=8 deixa as animações 8x mais lentas, para inspecionar quadro a quadro.
enum Anim {
    static let slow = Double(Legacy.env("SLOWMO") ?? "") ?? 1
    /// Expandir e recolher usam a MESMA animação, então levam o mesmo tempo.
    static let morph = Animation.spring(response: 0.38 * slow, dampingFraction: 0.88)
}

struct NotchView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchMetrics
    @ObservedObject var music: MusicStore = .disabled
    @Environment(\.layout) private var layout
    @Environment(\.modules) private var modules
    @ObservedObject var shell: ShellState = .placeholder

    /// Um único fundo preto que cresce (e é recortado com cantos animados). Cada estado desenha o
    /// conteúdo no seu tamanho final, e o fundo o revela ao crescer, em vez de trocar uma pílula por outra.
    var body: some View {
        let mode = store.mode
        let ordered = store.ordered
        let extras = NotchTabs.extras(music: music, pending: store.pending.count, modules: modules, shell: shell, sessionsEmpty: store.sessions.isEmpty, sessions: store.ordered, usage: store.showsUsageFootnote, showAll: store.listShowsAll)
        let size = layout.size(mode, notch: notch, sessions: ordered, attachments: !store.pastedImages.isEmpty, extras: extras, showAll: store.listShowsAll)
        // Na conversa e no terminal da pílula o conteúdo já ocupa a altura toda: a linha do uso vai na faixa de 16 pt acrescentada embaixo.
        let floating = notch.isFloating
        let shape = PillShape(radius: floating ? max(NotchLayout.radius(mode), 14) : NotchLayout.radius(mode), floating: floating)
        let footerOverlay = (extras.usage || extras.footerMusic) && (mode == .conversation || (mode == .expanded && extras.terminal))
        ZStack(alignment: .top) {
            pillBackground(mode, size: size)
            content(mode, ordered)
                .frame(width: size.width, height: size.height, alignment: .top)
                .overlay(alignment: .bottom) {
                    if footerOverlay {          // a música (se há) à esquerda e o uso à direita; o uso nunca é cortado, quem cede é a música
                        HStack(spacing: 8) {
                            if extras.footerMusic, let now = music.nowPlaying { FooterMusic(music: music, now: now) }
                            Spacer(minLength: 6)
                            if extras.usage { UsageFootnoteView(store: store).fixedSize().layoutPriority(2) }
                        }
                        .frame(height: NotchLayout.usageFooter).padding(.horizontal, NotchLayout.edge + 2).padding(.bottom, 3)
                    }
                }
                .id(mode)
                .transition(.asymmetric(
                    insertion: .opacity.animation(.easeIn(duration: 0.18 * Anim.slow).delay(0.1 * Anim.slow)),
                    removal: .opacity.animation(.easeOut(duration: 0.08 * Anim.slow))))
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .overlay { if floating && mode != .hidden { shape.stroke(Color.white.opacity(0.14), lineWidth: 1) } }          // flutuando, a borda e a sombra a separam do papel de parede (o notch real não precisa)
        .shadow(color: floating && mode != .hidden ? Color.black.opacity(0.45) : .clear, radius: 10, y: 4)
        .opacity(floating && mode == .hidden ? 0 : 1)          // escondida e solta: não desenha nada (só a faixa de gatilho do topo segue ativa)
        .animation(Anim.morph, value: size)
        .padding(.top, notch.topInset)          // flutuando, a pílula fica abaixo da barra de menus; a janela continua colada ao topo
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.shell, shell)
    }

    /// O fundo da pílula. Fechada (junto ao notch) é sempre preto opaco; aberta usa a opacidade e o desfoque escolhidos (os mesmos para tudo).
    /// Quando um terminal está à vista (na pílula ou em tela cheia) a cor é a do tema do terminal: assim há UMA camada só, e a opacidade
    /// que a barra mostra é a que se vê (duas camadas translúcidas, a da pílula e a do terminal, somariam). A faixa do notch fica sempre preta.
    @ViewBuilder private func pillBackground(_ mode: PillMode, size: CGSize) -> some View {
        let s = layout.settings
        let open = mode == .expanded || mode == .conversation
        let opacity = open ? s.surfaceOpacity : 1
        let themed = open && ((shell.terminal != nil && !shell.isFullscreen) || mode == .conversation)      // a conversa também usa a cor do tema do terminal
        let color = themed ? Color(nsColor: TerminalTheme.color(shell.appearance.theme.background)) : .black
        ZStack(alignment: .top) {
            TranslucentBackground(color: color, opacity: Appearance.clampOpacity(opacity), blur: s.surfaceBlurAmount)
            // A faixa do notch: fechada, preta (colada ao notch). Aberta, nada de preto: o topo tem a cor do resto da pílula
            // (o notch físico já é preto por ser o próprio hardware).
            if !open { Color.black.frame(height: notch.height) }
        }
    }

    @ViewBuilder private func content(_ mode: PillMode, _ ordered: [AgentSession]) -> some View {
        switch mode {
        case .hidden: Color.clear
        case .extended:
            ZStack(alignment: .top) {
                if layout.settings.activityGlow, store.activity != .idle, store.borderAlert == nil {   // alertas têm prioridade sobre a luz
                    ActivityGlow(phase: store.activity)
                }
                if store.borderAlert == .done { PillFlash(kind: .once, color: .flashGreen).id(store.doneFlashCount) }   // uma piscada
                Wings(store: store, notch: notch, iconSize: 16, music: music, shell: shell)
                if let ticker = shell.ticker {
                    TickerStrip(ticker: ticker) { item in                     // clicar abre a pílula na área do evento
                        ticker.dismiss()
                        shell.ci?.selectArea(item.area)
                        shell.choice = .ci
                        store.isExpanded = true
                    }
                    .frame(width: notch.width + layout.wing * 2).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        case .mini:
            ZStack(alignment: .top) {
                PillFlash(kind: .loop, color: .flashOrange)      // pulsa até você responder
                MiniView(store: store, notch: notch, music: music, shell: shell)
            }
        case .expanded: ExpandedView(store: store, notch: notch, sessions: ordered, music: music, shell: shell)
        case .conversation:
            if let id = store.openedID, let s = store.sessions.first(where: { $0.id == id }) {
                ConversationView(store: store, session: s, notch: notch, onFullscreen: {
                    store.back()                                      // sai da conversa (a tela cheia é da lista) e abre na sessão que você estava lendo
                    shell.fullscreenSelection = .agent(s.id)
                    shell.choice = .views
                    shell.setFullscreen(true)
                })
            } else if let h = store.historyReading {
                ConversationView(store: store, session: h.asSession, notch: notch, onResume: { store.back(); shell.resume(h); store.isExpanded = true }).id(h.id)
            }
        }
    }
}

/// Asas ao lado do notch: ícone (+ contador) à esquerda, uso do limite à direita.
struct Wings: View {
    @ObservedObject var store: SessionStore
    let notch: NotchMetrics
    let iconSize: CGFloat
    @ObservedObject var music: MusicStore = .disabled
    @ObservedObject var shell: ShellState = .placeholder      // terminais abertos entram no contador da asa
    @Environment(\.layout) private var layout
    @Environment(\.modules) private var modules

    var body: some View {
        claudeWings          // a estrela do Claude fica à esquerda em qualquer aba; a música só ocupa a direita quando não há notificação
    }

    /// Esquerda: a estrela do Claude (anima com atividade). Direita: o alerta mais urgente (árbitro), com "+N" se houver mais.
    private var claudeWings: some View {
        HStack(spacing: 0) {
            icon      // só a estrela do Claude, na cor dele: o número de sessões já está no alerta da direita e no cabeçalho aberto
            .frame(width: layout.wing)
            Spacer(minLength: 0)
            AlertWing(selection: (modules ?? ModuleRegistry.standard(store: store, music: music)).selection(now: store.clock),
                      usage: store.fiveHourNow, limit: store.limit, music: music)
                .frame(width: layout.wing)
        }
        .frame(height: layout.wingsHeight(notch))     // com altura extra, o conteúdo fica centrado na pílula
        .overlay(alignment: .bottom) { if let l = store.limit, layout.settings.showLimitLine { LimitLine(limit: l).padding(.horizontal, 10) } }      // a linha de progresso do limite na base da pílula
    }

    /// O glifo dos agentes fica sempre: ele só anima com atividade. Sem sessões ativas (a pílula está de pé só pela música), fica apagado.
    private var icon: some View {
        ClaudeStateStar(state: store.aggregateStar, size: iconSize).opacity(store.activeCount == 0 ? 0.35 : 1)          // o mesmo desenho dos cards e das linhas
            .overlay { if store.limit?.stage == .exhausted { StrikeThrough(size: iconSize) } }      // limite esgotado: a estrela riscada
    }
}

/// A asa direita: desenha o alerta que o árbitro escolheu. Música e uso do limite reaproveitam os componentes de sempre.
struct AlertWing: View {
    let selection: AlertSelection
    let usage: Double?
    var limit: UsageLimit? = nil
    @ObservedObject var music: MusicStore
    @Environment(\.layout) private var layout

    static let rotationSeconds: TimeInterval = 3

    /// O que reveza na asa direita: só as pendências (2026-11-18), uma por tipo de glifo, na ordem do árbitro: o que espera você (pedido, compromisso perto,
    /// concluída, erro) e o limite de uso urgente. A música NÃO entra: ela é para quando não há nada pendente (a asa mostra o alerta principal, que então é a
    /// música, ou o uso do limite). Com uma pendência só também não há revezamento.
    var rotation: [Alert] { Self.rotation(selection) }

    static func rotation(_ selection: AlertSelection) -> [Alert] {
        var seen = Set<String>()
        return ([selection.primary].compactMap { $0 } + selection.others).filter { $0.isNoteworthy || ($0.type == .usage && $0.urgent) }
            .filter { seen.insert("\($0.module)|\($0.type)|\($0.wing.glyph)").inserted }
    }

    /// O alerta que a asa mostra num instante (a mesma conta do revezamento da tela): com um só, ele; com vários, o do ciclo de 3 s.
    static func current(_ selection: AlertSelection, at date: Date) -> Alert? {
        let cycle = rotation(selection)
        guard cycle.count > 1 else { return selection.primary }
        return cycle[Int(date.timeIntervalSinceReferenceDate / rotationSeconds) % cycle.count]
    }

    var body: some View {
        let cycle = rotation
        Group {
            if cycle.count > 1 {
                TimelineView(.periodic(from: .now, by: Self.rotationSeconds)) { ctx in
                    content(for: cycle[Int(ctx.date.timeIntervalSinceReferenceDate / Self.rotationSeconds) % cycle.count])
                        .transition(.opacity)
                }
            } else {
                content(for: selection.primary)
            }
        }
    }

    @ViewBuilder private func content(for alert: Alert?) -> some View {
        if let l = limit, l.stage == .exhausted, alert == nil || alert?.type == .usage || alert?.type == .music {
            LimitTime(limit: l)                // esgotado: o tempo até voltar, no lugar do anel (a linha da base já mostra o resto)
        } else if let a = alert {
            if a.module == .ci { ciWing(a) } else {
            switch a.type {
            case .approval: stateWing(.needsYou, a.wing.text)
            case .error: stateWing(a.state ?? .error, a.wing.text)
            case .done: stateWing(.done, a.wing.text)
            case .music:
                if let now = music.nowPlaying {
                    MusicBadge(now: now, artwork: music.artwork, barColor: music.color(.bars, playing: now.isPlaying, settings: layout.settings))
                }
            case .usage: UsageBadge(value: usage)
            case .meeting:          // o compromisso perto: o calendário roxo e quanto falta ("8m", "já")
                HStack(spacing: 4) {
                    Image(systemName: "calendar").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.calendar)
                    if !a.wing.text.isEmpty { Text(a.wing.text).font(.system(size: Typo.meta, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Color.calendar) }
                }
                .accessibilityLabel("\(a.title), \(a.detail)")
            }
            }
        } else {
            UsageBadge(value: nil)
        }
    }

    /// O aviso de CI na asa: o glifo do tipo (não o do estado) na cor da gravidade e quantos há do mesmo tipo ("↗ 3").
    private func ciWing(_ a: Alert) -> some View {
        let color: Color = a.state == .error ? .bad : (a.state == .done ? .ok : (a.wing.glyph == "plus.circle" ? .info : .warn))
        return HStack(spacing: 4) {
            Image(systemName: a.wing.glyph).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
            if !a.wing.text.isEmpty { Text(a.wing.text).font(.system(size: Typo.meta, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(Ink.primary)) }
        }
        .accessibilityLabel(a.title)
    }

    private func stateWing(_ state: UIState, _ text: String) -> some View {
        HStack(spacing: 4) {
            StateIcon(state: state, size: 14)
            if !text.isEmpty {
                Text(text).font(.system(size: Typo.meta, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(Ink.primary))
            }
        }
    }
}

struct UsageBadge: View {
    let value: Double?
    var body: some View {
        if let v = value {
            Pulsing(period: 1.2, low: 0.45, active: v >= SessionStore.tokenThreshold) {
                HStack(spacing: 5) {
                    Ring(value: v)
                    Text("\(Int((v * 100).rounded()))%").font(.system(size: Typo.meta, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(Color.level(v))
                }
            }
        } else {
            Text("–").font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary))
        }
    }
}

/// Mini estendida: o cartão do alerta mais urgente (hoje, o pedido de aprovação da vez), com as ações.
struct MiniView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchMetrics
    @ObservedObject var music: MusicStore = .disabled
    @ObservedObject var shell: ShellState = .placeholder

    var body: some View {
        VStack(spacing: 0) {
            Wings(store: store, notch: notch, iconSize: 14, music: music, shell: shell)
            if let alert = AgentsAlertSource(store: store).alerts.first(where: { $0.type == .approval }) {
                AlertCard(alert: alert, perform: { run($0, on: alert) }, onTapBody: { alert.ref.map { store.open($0) } })
                    .padding(.leading, 16).padding(.trailing, 8).padding(.bottom, 6)
                if let preview = ApprovalPreview.forMini(sessions: store.sessions) {
                    MiniDiffPreview(path: preview.path, rendered: preview.rendered)
                        .padding(.leading, 16).padding(.trailing, 12).padding(.bottom, 6)
                }
            } else if let ci = store.activeCICard {          // aviso de CI (build falhou, item em revisão...): cartão por um tempo
                AlertCard(alert: ci, perform: { runCI($0, on: ci) }, onTapBody: { shell.openRepos(alertID: ci.id); store.hideCICard() })          // o corpo do cartão leva ao app (o detalhe); "Azure ↗" vai direto
                    .padding(.leading, 16).padding(.trailing, 8).padding(.bottom, 6)
            }
        }
    }

    private func openCI(_ alert: Alert) {
        if let url = shell.ciAlerts?.visibleAlerts.first(where: { $0.id == alert.id })?.url { NSWorkspace.shared.open(url) }
    }

    private func runCI(_ action: AlertAction, on alert: Alert) {
        switch action.id {
        case "open": openCI(alert); store.hideCICard()
        case "app": shell.openRepos(alertID: alert.id); store.hideCICard()          // o detalhe no app, com o aviso em destaque
        case "dismiss": shell.ciAlerts?.dismiss(alert.id); store.hideCICard()
        default: break
        }
    }

    /// Traduz a ação do cartão para o que o app já fazia.
    private func run(_ action: AlertAction, on alert: Alert) {
        guard let id = alert.ref, let session = store.sessions.first(where: { $0.id == id }) else { return }
        switch action.id {
        case "deny": store.decide(id, approve: false, via: .mini)
        case "approve": store.decide(id, approve: true, via: .mini)
        case "always": store.alwaysAllow(id, via: .mini)
        case "expand": store.isExpanded = true
        case "terminal": TerminalOpener.focus(session)
        default: break
        }
    }
}

struct ExpandedView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchMetrics
    let sessions: [AgentSession]
    @ObservedObject var music: MusicStore = .disabled
    @Environment(\.layout) private var layout
    @Environment(\.modules) private var modules
    /// Observado de verdade (não por Environment, que não avisa mudanças): escolher a aba Notas precisa redesenhar a lista na hora.
    @ObservedObject var shell: ShellState

    private var newNotch: Bool { shell.newNotch() }

    /// "＋ Novo" abre a busca de projetos por cima da aba; de novo, volta para Agentes.
    private func toggleNew() {
        withAnimation(Anim.morph) { shell.selectTab(shell.showsProjects() ? .view(music.hasMusic ? .mesclado : .claude) : .projects, music: music) }
    }

    /// Os contadores das abas do notch novo: laranja = pede você, vermelho = algo quebrou, cinza = só a quantidade.
    private var tabCounts: [String: TabCount] {
        guard newNotch else { return [:] }
        var out: [String: TabCount] = [:]
        let pending = store.pending.count
        if pending > 0 { out["claude"] = TabCount(n: pending, tone: .attention); out["mesclado"] = out["claude"] }
        let live = shell.plainTerminals.filter { $0.exitCode == nil }.count          // os do Claude contam em Agentes
        if live > 0 { out["terminals"] = TabCount(n: live) }
        let alerts = shell.ciAlerts?.notchAlerts ?? []
        if !alerts.isEmpty { out["ci"] = TabCount(n: alerts.count, tone: alerts.contains { $0.kind == .buildFailed || $0.kind == .checkFailed } ? .broken : .attention) }
        else if let mine = shell.ci?.snapshot?.board?.myItems.count, mine > 0 { out["ci"] = TabCount(n: mine) }          // sem aviso: quantos itens estão no seu nome (cinza)
        return out
    }

    private var extras: ListExtras { NotchTabs.extras(music: music, pending: store.pending.count, modules: modules, shell: shell, sessionsEmpty: store.sessions.isEmpty, sessions: store.ordered, usage: store.showsUsageFootnote, showAll: store.listShowsAll) }

    var body: some View {
        listBody
    }

    @ViewBuilder private var listBody: some View {
        let rows = Array(sessions.prefix(layout.maxRows))
        VStack(spacing: NotchLayout.listGap) {
            header.frame(height: notch.height).zIndex(1)  // mesma faixa do notch físico; acima das linhas para o balão do uso não ficar por baixo
            if extras.terminal, let session = shell.terminal {
                if extras.tabs {          // as abas continuam à mão com o terminal à vista: clicar numa sai do terminal e vai para ela
                    ViewModeTabs(music: music, shell: shell, sessionsEmpty: store.sessions.isEmpty, counts: tabCounts).frame(height: NotchLayout.tabBar).padding(.horizontal, NotchLayout.edge)
                }
                TerminalPanel(shell: shell, store: store, session: session)
                    .frame(height: layout.terminalPanelHeight).padding(.horizontal, NotchLayout.edge)
            } else if extras.unified {          // notch em tela única
                UnifiedNotchView(store: store, shell: shell, music: music,
                                 model: NotchTabs.unifiedModel(music: music, modules: modules, shell: shell, sessions: store.ordered, showAll: store.listShowsAll, usage: store.showsUsageFootnote))
                    .frame(height: extras.panelHeight).padding(.horizontal, NotchLayout.edge)
            } else {
            if extras.tabs {
                ViewModeTabs(music: music, shell: shell, sessionsEmpty: store.sessions.isEmpty, counts: tabCounts).frame(height: NotchLayout.tabBar).padding(.horizontal, NotchLayout.edge)
            }
            if extras.ci, let ci = shell.ci, let ciAlerts = shell.ciAlerts {
                if newNotch { ReposAlertsPanel(shell: shell, ci: ci, alerts: ciAlerts).frame(height: extras.panelHeight ?? NotchLayout.ciPanel).padding(.horizontal, NotchLayout.edge) }          // notch novo: só os avisos
                else { CIPanel(store: ci, alerts: ciAlerts).frame(height: NotchLayout.ciPanel).padding(.horizontal, NotchLayout.edge) }
            } else if extras.terminals {
                TerminalsTabPanel(shell: shell).frame(height: extras.panelHeight ?? NotchLayout.projectsPanel).padding(.horizontal, NotchLayout.edge)
            } else if extras.projects, let catalog = shell.projects, let opener = shell.opener {
                ProjectsPanel(catalog: catalog, store: store, opener: opener, shell: shell, showsChips: !newNotch).frame(height: extras.panelHeight ?? NotchLayout.projectsPanel).padding(.horizontal, NotchLayout.edge)
            } else if extras.notes {
                NotesPanel(notes: shell.notes, store: store, ui: shell.notesUI, shell: shell).frame(height: extras.panelHeight ?? NotchLayout.notesPanel).padding(.horizontal, NotchLayout.edge)
            } else if music.effectiveMode == .spotify, let now = music.nowPlaying {
                if !store.pending.isEmpty {
                    PendingBanner(store: store, music: music).frame(height: NotchLayout.banner).padding(.horizontal, NotchLayout.edge)
                }
                SpotifyPanel(music: music, now: now)
                    .frame(height: NotchLayout.playerPanel + (music.listExtras.lyrics ? NotchLayout.lyricsBlock + 8 : 0))
                    .padding(.horizontal, NotchLayout.edge + 2)
            } else {
                sessionList(rows).padding(.horizontal, NotchLayout.edge)
            }
            }
            Spacer(minLength: 0)
            if extras.usage && !extras.terminal {
                HStack { Spacer(minLength: 0); UsageFootnoteView(store: store) }.frame(height: NotchLayout.usageFooter).padding(.horizontal, NotchLayout.edge + 2).padding(.top, -NotchLayout.usageLift)
            }
        }
        .padding(.bottom, NotchLayout.edge - 2)
        // O fundo da pílula é o mesmo em todas as abas (a Música não pinta mais a capa atrás da lista): a capa fica só no player.
    }

    /// Lista de sessões. Com mais sessões que linhas visíveis, a lista rola; tocar em "+N mais" mostra todas (até o limite da tela).
    @ViewBuilder private func sessionList(_ rows: [AgentSession]) -> some View {
        VStack(spacing: 8) {
            if sessions.count > rows.count {
                let viewport = layout.listViewport(notch: notch, sessions: sessions, showAll: store.listShowsAll, extras: extras)
                GeometryReader { g in
                    ScrollView {
                        VStack(spacing: 8) { ForEach(sessions) { SessionRow(session: $0, store: store) } }
                    }
                    .environment(\.hoverClip, g.frame(in: .named(HoverField.space)))
                }
                .frame(height: viewport)
                moreButton(hidden: sessions.count - rows.count)
            } else {
                ForEach(rows) { SessionRow(session: $0, store: store) }      // ordem estável; o verde só marca, não move
            }
            if music.listExtras.strip, let now = music.nowPlaying {
                if extras.thinStrip { MusicThinStrip(music: music, now: now) }          // notch novo: a faixa fina
                else { MusicStrip(music: music, now: now).frame(height: NotchLayout.musicStrip) }
            }
            if extras.history > 0, let history = shell.history {
                HistoryBlock(store: store, shell: shell, history: history, liveSessions: store.sessions).padding(.top, 0)
            }
        }
    }

    private func moreButton(hidden: Int) -> some View {
        Button {
            withAnimation(Anim.morph) { store.listShowsAll.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(store.listShowsAll ? "Mostrar menos" : "+\(hidden) mais · toque para ver todas")
                Image(systemName: store.listShowsAll ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.secondary))
            .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .accessibilityLabel(store.listShowsAll ? "Mostrar menos sessões" : "Mostrar todas as sessões")
    }

    /// Faixa do topo: o miolo é o notch físico; as duas laterais ficam entre ele e a borda da pílula.
    private var header: some View {
        let wingW = (layout.expandedWidth - notch.width) / 2
        return HStack(spacing: 0) {
            HStack(spacing: 4) {
                ClaudeStateStar(state: store.aggregateStar, size: 15).padding(.trailing, 2)      // o cabeçalho não muda com a aba: é sempre o resumo dos agentes, igual à pílula fechada
                Text(store.sessions.isEmpty ? "Sem sessões" : store.sessions.count == 1 ? "1 sessão" : "\(store.sessions.count) sessões")
                    .font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)       // asa estreita: o texto encolhe
            }
            .padding(.leading, NotchLayout.edge + 2).frame(width: wingW, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if newNotch && !extras.terminal && !extras.unified { NewButton(open: shell.showsProjects()) { toggleNew() } }          // na tela única, o "Abrir" fica no pé          // "＋ Novo": abrir um projeto (Claude ou terminal) em qualquer aba
                if extras.unified || (newNotch && extras.terminal), let cal = shell.calendar, cal.access != .off {          // o calendário quando você quiser (desenho A de 2026-11-17), também com um terminal à vista
                    let soon = CalendarDay.moment(cal.upcoming, now: Date()).showsStrip && cal.access == .granted
                    IconButton(symbol: "calendar", tint: shell.calendarOpen ? Color.calendar : .white.opacity(0.75),
                               label: shell.calendarOpen ? "Fechar o calendário" : "Calendário", flat: true) {
                        withAnimation(Anim.morph) {
                            if extras.terminal { shell.hideTerminal(byUser: true); shell.calendarDay = 0; shell.calendarOpen = true }          // com um terminal à vista: volta à tela única já no calendário
                            else { shell.toggleCalendar() }
                        }
                    }
                        .overlay(alignment: .topTrailing) { if soon && !shell.calendarOpen { Circle().fill(Color.calendar).frame(width: 6, height: 6).offset(x: -3, y: 3).allowsHitTesting(false) } }          // ponto roxo: algo em até 1 h
                }
                if !extras.terminal || newNotch {          // no notch antigo, com um terminal à vista, o cabeçalho dele já tem o botão de tela cheia
                    IconButton(symbol: "arrow.up.left.and.arrow.down.right", tint: .white.opacity(0.75), label: "Tela cheia", flat: extras.unified || newNotch) { shell.setFullscreen(true) }
                }
                SettingsGearButton(store: store, flat: extras.unified || newNotch)          // notch novo: sem círculo, acende com o mouse
            }
            .padding(.trailing, NotchLayout.edge - 1).frame(width: wingW, alignment: .trailing)
        }
    }

    /// Dois limites empilhados (5 h em cima, semana embaixo). Cada linha: tempo até reiniciar, barra e %.
    /// O detalhe (nome, quanto resta, hora do reinício) aparece num balão ao parar o mouse sobre a linha.
    @ViewBuilder private var usage: some View {
        if let u = store.usage, let now = store.fiveHourNow {
            VStack(alignment: .trailing, spacing: 2) {
                UsageMeter(title: "Janela de 5 horas", label: "5h", value: now, resetsAt: u.upcomingFiveHourReset(now: store.clock), now: store.clock)
                if let week = store.sevenDayNow {
                    UsageMeter(title: "Limite semanal (7 dias)", label: "7d", value: week, resetsAt: u.upcomingSevenDayReset(now: store.clock), now: store.clock, tipOffset: 19)
                }
            }
            .frame(maxWidth: 166)
        }
    }
}

/// Barra de uso: cheia proporcionalmente, com a cor do nível (verde, amarelo ou vermelho). Largura flexível.
struct UsageBar: View {
    let value: Double
    var body: some View {
        Capsule().fill(.white.opacity(0.13))
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Color.level(value)).frame(width: g.size.width * min(max(value, 0), 1))
                }
            }
            .frame(height: 6)
    }
}

/// "±3": quantos arquivos o Claude mudou nesta sessão; clicar abre a lista no projeto. Só aparece com a sessão parada e o cálculo pronto.
struct SessionChangesChip: View {
    let session: AgentSession
    @ObservedObject var changes: SessionChangesStore
    let open: (String) -> Void          // recebe a raiz do repositório

    var body: some View {
        if session.status != .working, let n = changes.results[session.id]?.changes.count, n > 0, let repo = changes.baselines[session.id]?.repo {
            Button { open(repo) } label: {
                Label("\(n)", systemImage: "plusminus").labelStyle(CompactLabelStyle())
                    .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().foregroundStyle(Color.warn)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color.warn.opacity(0.14), in: Capsule()).fixedSize().contentShape(Capsule())
            }
            .buttonStyle(.plain).pointerCursor()
            .accessibilityLabel("\(n) arquivos mudaram nesta sessão. Ver mudanças")
        }
    }
}

struct SessionRow: View {
    let session: AgentSession
    @ObservedObject var store: SessionStore
    var outside = false          // faixa da tela cheia: a sessão roda fora do Filchr (só leitura aqui), e o card leva a etiqueta "de fora"
    var card = false             // faixa da tela cheia: trilho colorido de estado, a palavra do estado e o cronômetro de quem roda
    var title: String? = nil          // o nome da conversa (título do Claude ou primeira mensagem); sem ele, o projeto. Vem do ambiente quando não é passado
    var terminal: TerminalSession? = nil          // faixa da tela cheia: o terminal do Filchr onde a sessão roda (o ✕ do card o fecha)
    var flat = false             // notch em tela única: dentro de um painel, sem cartão (só o pedido e a concluída não vista ganham fundo)
    @Environment(\.shell) private var shell
    @ObservedObject private var ptyBackground = PtyBackgroundStore.shared
    @ObservedObject private var handoffQueue = HandoffQueue.shared
    @ObservedObject private var handoffPrompts = HandoffPromptState.shared
    @State private var hovering = false
    @State private var dwell: Task<Void, Never>?

    var body: some View {
        let risky = NotchLayout.isRiskyPending(session)
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                dot.frame(width: 22, height: 22)      // espaço fixo: o ponto animado (com anel) não desloca o texto das outras linhas
                VStack(alignment: .leading, spacing: 1) {
                    if let title = title ?? shell?.sessionTitles.titles[session.id] {
                        // O nome da conversa em cima; embaixo o projeto (etiqueta) e o que acontece agora.
                        Text(title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
                        // Numa barra estreita a etiqueta ("de fora", ferramenta) é a primeira a sair: ela nunca empurra o card para além da barra.
                        ViewThatFits(in: .horizontal) {
                            ForEach(Array([(true, CGFloat(96)), (false, 96), (false, 60)].enumerated()), id: \.offset) { _, opt in
                                let withChip = opt.0
                                HStack(spacing: 6) {
                                    ProjectTag(name: session.project, maxWidth: opt.1)
                                    if withChip {
                                        if outside { OutsideChipMenu(session: session) }
                                        else if AgentKind(tool: session.tool) != .claude { AgentChip(tool: session.tool) }          // a estrela (card) e o ponto de estado já dizem "Claude"
                                        if let todo = session.todo, session.status != .error { TodoChip(todo: todo) }
                                        if handoffQueue.isWaiting(session.id) { HandoffWaitChip() }
                                    }
                                    detail(risky: risky)
                                        .font(.system(size: Typo.meta, design: risky ? .monospaced : .default)).foregroundStyle(risky ? Color.claude : .white.opacity(Ink.secondary))
                                        .lineLimit(risky ? 2 : 1).truncationMode(.tail)
                                }
                            }
                        }
                    } else {
                        // Os chips de tarefas e de PR são os primeiros a sair quando a linha aperta: o nome do projeto nunca encolhe por causa deles.
                        ViewThatFits(in: .horizontal) {
                            untitledHeader(todo: true, pr: true)
                            untitledHeader(todo: false, pr: true)          // o PR pesa mais que o andamento das tarefas
                            untitledHeader(todo: false, pr: false)
                        }
                        detail(risky: risky)
                            .font(.system(size: Typo.meta, design: risky ? .monospaced : .default)).foregroundStyle(risky ? Color.claude : .white.opacity(Ink.secondary))
                            .lineLimit(risky ? 2 : 1).truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { store.open(session.id) }   // clique abre a conversa
            .pointerCursor()
            trailing
        }
        .padding(.leading, 13).padding(.trailing, 7)
        .frame(height: NotchLayout.rowHeight(session))
        // Só a posição do mouse vinda do controlador da janela (vale com a pílula em segundo plano e na janela do app). O `.onHover` nativo ficou de fora:
        // os ícones (terminal e ×) só existem com o mouse em cima, e inserir uma view sob o cursor fazia o AppKit avisar "saiu" e "entrou" de novo,
        // o que apagava e acendia os ícones em loop e o cursor piscava entre a mão e a seta.
        .hoverTracking { setHover($0) }
        .onDisappear { dwell?.cancel() }
        .contextMenu {
            if session.isUnseenDone { Button("Marcar como vista") { store.markSeen(session.id) } }
            Button("Marcar todas como vistas") { store.markAllSeen() }.disabled(store.unseenCount == 0)
            Divider()
            Button("Remover da lista") { store.dismiss(session.id) }.disabled(session.status == .waitingApproval)
            Button("Limpar sessões concluídas") { store.dismissFinished() }.disabled(!store.hasFinished)
            Divider()
            Button("Abrir no terminal") { TerminalOpener.focus(session) }
            HandoffMenu(session: session)          // conversa que roda fora do Filchr: encerra o Claude de lá e retoma a mesma conversa aqui
            if let pty = ptyBackground.session(forProcess: session.pid) { Button("Continuar no Filchr") { ptyBackground.show(pty) } }          // a conversa vive no ptyd (Filchr claude em outro terminal): o Filchr assume
        }
        .background(rowFill, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(alignment: .leading) { if card { Rectangle().fill(FullscreenAgents.railColor(phase)).frame(width: 4).accessibilityHidden(true) } }
        .animation(.easeOut(duration: 0.45), value: session.unseen)      // o verde apaga no lugar, sem pulo
        .animation(Hover.ease, value: hovering)
    }

    @ViewBuilder private func untitledHeader(todo showTodo: Bool, pr showPR: Bool) -> some View {
        HStack(spacing: 6) {
            Text(session.project).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            if outside { OutsideChipMenu(session: session) }          // uma etiqueta só: com duas o nome do projeto não cabia
            else if AgentKind(tool: session.tool) != .claude { AgentChip(tool: session.tool) }          // a estrela já diz "Claude": a etiqueta só aparece para outro agente
            if showTodo, let todo = session.todo, session.status != .error { TodoChip(todo: todo) }
            if showPR, handoffQueue.isWaiting(session.id) { HandoffWaitChip() }
        }
    }

    private var phase: FullscreenAgents.Phase { FullscreenAgents.phase(of: session) }
    /// Os ícones à direita aparecem com o mouse em cima, ou enquanto o card pergunta "encerrar o terminal?".
    private var showIcons: Bool { hovering || (terminal.map { shell?.confirmingEnd == $0.id } ?? false) || handoffPrompts.activePrompt(for: session.id) != nil }

    private func setHover(_ inside: Bool) {
        guard inside != hovering else { return }
        HoverDebug.log("card \(session.project) \(inside ? "entrou" : "saiu") mouse=\(HoverField.shared.mouse.map { "\(Int($0.x)),\(Int($0.y))" } ?? "nil") dono=\(HoverField.shared.mouseHost)")
        hovering = inside
        dwell?.cancel()
        // Ficou 1,5 s com o mouse em cima de uma conclusão não vista: você viu, o destaque some.
        if inside, session.isUnseenDone {
            dwell = Task { try? await Task.sleep(for: .milliseconds(1500)); if !Task.isCancelled { store.markSeen(session.id) } }
        }
    }

    /// Detalhe da linha. Em atividade: "Pensando…" brilhando, ou o selo da ferramenta em execução; senão, o texto de sempre.
    @ViewBuilder private func detail(risky: Bool) -> some View {
        if let p = handoffPrompts.prompt(for: session.id) {          // "Continuar no Filchr" perguntando (ou andando) no próprio card, sem janela modal
            Text(HandoffPromptText.text(p, termApp: session.termApp, cwd: session.cwd))
        } else {
        switch (session.status, store.livePhase(session)) {
        case (.working, .thinking): ShimmerText(text: "Pensando…")
        case (.working, .tool) where !session.toolName.isEmpty: ToolChip(name: session.toolName, command: session.command)
        default: Text((risky ? "⚠︎ " : "") + (session.manual ? "Responda no terminal" : session.detail))
        }
        }
    }

    /// Fundo da linha. Ao passar o mouse ele pega o tom do estado (azul trabalhando, laranja precisa de você, verde concluída).
    private var rowFill: Color {
        if session.status == .waitingApproval { return Color.claude.opacity(hovering ? 0.26 : 0.16) }
        if session.isUnseenDone { return Color.alertGreen.opacity(hovering ? 0.26 : 0.16) }
        return hovering ? Self.hoverTint(session.status).opacity(0.15) : (flat ? Color.clear : Color.white.opacity(0.07))
    }

    static func hoverTint(_ s: AgentStatus) -> Color {
        switch s {
        case .working: return .info
        case .done: return .alertGreen
        case .waitingApproval: return .claude
        case .error: return .bad
        }
    }

    /// Estado da sessão: cor e forma (precisa de você, trabalhando, concluída, erro). Concluída já vista fica mais apagada.
    @ViewBuilder private var dot: some View {
        // A mesma estrela em todo lugar (pílula, lista, cards): pensando respira, ferramenta gira, pedindo você pulsa forte, concluída pisca com o ✓.
        ClaudeStateStar(state: FullscreenAgents.starState(for: phase, agentPhase: store.livePhase(session)), size: 16)
    }

    @ViewBuilder private var trailing: some View {
        if session.status == .waitingApproval {
            HStack(spacing: session.manual ? 2 : 12) {
                if session.manual {
                    TextActionButton(title: "Abrir terminal") { TerminalOpener.focus(session) }
                } else {
                    IconButton(symbol: "xmark", tint: .bad, label: "Negar") { store.decide(session.id, approve: false) }
                    if store.suggestedRule(for: session) != nil {
                        IconButton(symbol: "checkmark.seal", tint: .claude, label: "Sempre permitir neste projeto") { store.alwaysAllow(session.id) }
                    }
                    IconButton(symbol: "checkmark", tint: .ok, label: "Aprovar") { store.decide(session.id, approve: true) }
                }
            }
        } else {
            // O tempo e os ícones (terminal e ×) ocupam o MESMO lugar, e só a opacidade troca: nada entra nem sai da árvore com o mouse. Antes os ícones
            // eram inseridos sob o cursor, o que refazia as áreas de clique e de cursor a cada entrada e saída e o hover do card se misturava com o dos botões.
            HStack(spacing: 4) {
                changesChip
                ZStack(alignment: .trailing) {
                    TimelineView(.periodic(from: .now, by: session.status == .working ? 1 : 30)) { ctx in
                        // Sempre tempo relativo e na mesma coluna: concluída, há quanto tempo acabou; em andamento, há quanto tempo começou.
                        // No card da tela cheia, quem roda mostra o cronômetro, e a palavra do estado vai por cima.
                        let t = ctx.date.timeIntervalSince(session.status == .done ? session.updatedAt : session.startedAt)
                        VStack(alignment: .trailing, spacing: 1) {
                            if card { Text(phase.label).font(.system(size: Typo.caption, weight: .bold)).textCase(.uppercase).foregroundStyle(FullscreenAgents.railColor(phase)).lineLimit(1).fixedSize() }
                            // Uma regra só (pílula e app): quem trabalha mostra o cronômetro em azul; quem terminou, há quanto tempo.
                            Text(session.status == .working ? Self.elapsed(t) : Self.ago(t))
                                .font(.system(size: Typo.meta, weight: session.isUnseenDone ? .semibold : .regular)).monospacedDigit()
                                .foregroundStyle(session.isUnseenDone ? Color.unseenText : (session.status == .working ? Color.info : .white.opacity(Ink.secondary)))
                        }
                    }
                    .padding(.trailing, 6).opacity(showIcons ? 0 : 1).allowsHitTesting(false)
                    HStack(spacing: 2) {
                        if let terminal, let shell {          // no app, o ✕ de quem roda num terminal do Filchr fecha esse terminal (o notch não passa o terminal)
                            CardCloseButton(shell: shell, terminal: terminal, pointer: showIcons)
                        } else {
                            TerminalIconButton(session: session, tint: .white.opacity(0.7), pointer: showIcons) { store.markSeen(session.id) }      // abrir o terminal conta como ver
                            IconButton(symbol: "xmark", tint: .white.opacity(0.7), label: "Remover da lista", pointer: showIcons) { store.dismiss(session.id) }
                        }
                    }
                    .opacity(showIcons ? 1 : 0).allowsHitTesting(showIcons)
                    .accessibilityHidden(!showIcons)
                }
            }
        }
    }

    /// O "±N" das mudanças da sessão (nada se não há retrato do início ou nada mudou).
    @ViewBuilder private var changesChip: some View {
        if let shell { SessionChangesChip(session: session, changes: shell.sessionChanges) { repo in shell.showSessionChanges(repo: repo, sessionID: session.id) } }
    }

    /// Sessão parada: há quanto tempo terminou a última resposta.
    static func ago(_ t: TimeInterval) -> String {
        let m = Int(max(t, 0) / 60)
        if m < 1 { return "agora" }
        return m < 60 ? "há \(m) min" : "há \(m / 60) h"
    }

    static func elapsed(_ t: TimeInterval) -> String {
        let s = max(Int(t), 0)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A linha de progresso do limite na base da pílula fechada: cresce com o uso (âmbar a partir de 85%, laranja a partir de 95%) e, esgotado, começa cheia e esvazia
/// até a hora de voltar (âmbar para 5 h, vermelha para a semana). Pulsa devagar no crítico e no esgotado, salvo com "reduzir movimento".
struct LimitLine: View {
    let limit: UsageLimit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func color(_ l: UsageLimit) -> Color {
        switch l.stage {
        case .warning: return .warn
        case .critical: return Color(red: 0.94, green: 0.60, blue: 0.32)
        case .exhausted: return l.window == .week ? .bad : .warn
        }
    }

    var body: some View {
        let pulses = limit.stage != .warning && !reduceMotion
        Capsule().fill(Color.white.opacity(0.08)).frame(height: 2)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Self.color(limit)).frame(width: max(2, g.size.width * limit.progress))
                        .shadow(color: Self.color(limit).opacity(0.7), radius: 3)
                }
            }
            .modifier(SlowPulse(active: pulses))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(limit.stage == .exhausted ? "Limite de \(limit.label) esgotado, volta em \(limit.resetText() ?? "?")" : "Limite de \(limit.label) a \(Int((limit.progress * 100).rounded()))%")
    }
}

private struct SlowPulse: ViewModifier {
    let active: Bool
    @State private var on = false
    func body(content: Content) -> some View {
        content.opacity(active ? (on ? 0.5 : 1) : 1)
            .onAppear { if active { withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { on = true } } }
    }
}

/// O tempo até o limite voltar, na asa direita.
struct LimitTime: View {
    let limit: UsageLimit
    var body: some View {
        if let t = limit.resetText() {
            Text(t).font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().foregroundStyle(LimitLine.color(limit)).lineLimit(1).minimumScaleFactor(0.7).padding(.trailing, 8)      // "sex 09:00" cabe na asa estreita encolhendo um pouco
                .accessibilityLabel("O limite de \(limit.label) volta em \(t)")
        }
    }
}

/// O risco vermelho sobre a estrela quando o limite esgota.
struct StrikeThrough: View {
    let size: CGFloat
    var body: some View {
        Capsule().fill(Color.bad).frame(width: size + 4, height: 2).rotationEffect(.degrees(-35))
    }
}

/// O botão "＋ Novo" do cabeçalho do notch novo. Aberto, vira "Fechar".
struct NewButton: View {
    let open: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: open ? "xmark" : "plus").font(.system(size: 9, weight: .bold))
                Text(open ? "Fechar" : "Novo")
            }
            .font(.system(size: Typo.meta, weight: .semibold))
            .foregroundStyle(open ? Color.ink1 : .black)
            .padding(.horizontal, 9).frame(height: 22)
            .background(open ? Color.white.opacity(0.14) : Color.white, in: Capsule())
            .contentShape(Capsule())
            .fixedSize()          // nunca "N…": o nome inteiro sempre cabe
        }
        .buttonStyle(.plain).pointerCursor()
        .help(open ? "Fechar a busca de projetos" : "Abrir o Claude ou um terminal num projeto")
        .accessibilityLabel(open ? "Fechar a busca de projetos" : "Novo: abrir o Claude ou um terminal num projeto")
    }
}

/// A aba Terminais do notch novo: os terminais comuns abertos no Filchr (os do Claude ficam em Agentes), um card por terminal (o mesmo da barra do app).
/// Clicar abre o terminal na pílula (é por aqui que se fala com o Claude); o ✕ fecha, com confirmação se há o que perder.
struct TerminalsTabPanel: View {
    @ObservedObject var shell: ShellState

    var body: some View {
        VStack(spacing: 6) {
            if shell.plainTerminals.isEmpty {
                VStack(spacing: 4) {
                    Text("Nenhum terminal aberto").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1)
                    Text("Os terminais do Claude ficam em Agentes. \u{201C}＋ Novo\u{201D} abre um terminal num projeto.").font(.system(size: Typo.meta)).foregroundStyle(Color.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(shell.plainTerminals) { t in
                            TerminalCardRow(shell: shell, terminal: t, selected: false) { withAnimation(Anim.morph) { shell.showTerminal(t) } }
                                .clipShape(RoundedRectangle(cornerRadius: Radius.card))          // o filete de estado acompanha o canto, como nas outras linhas
                        }
                    }
                }
                if shell.exitedPlainTerminalCount > 0 {
                    Button { shell.clearExited() } label: {
                        Text("Limpar \(shell.exitedPlainTerminalCount) que já saíram").font(.system(size: Typo.meta)).foregroundStyle(Color.ink2)
                            .frame(maxWidth: .infinity, alignment: .trailing).frame(height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).pointerCursor()
                }
            }
        }
    }
}

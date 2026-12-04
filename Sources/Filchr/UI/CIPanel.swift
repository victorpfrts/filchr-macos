import SwiftUI

/// A aba "Repos": três áreas (PRs, Pipelines e Board) com um seletor no topo. Só leitura; clicar abre no navegador.
struct CIPanel: View {
    @ObservedObject var store: CIStore
    @ObservedObject var alerts: CIAlertSource
    @ObservedObject private var prefs = Preferences.shared
    @State private var showOtherReviews = false
    @State private var showResolved = false
    @State private var expandedItems: Set<Int> = []
    private static let runsShown = 8

    var body: some View {
        VStack(spacing: 8) {
            areaPicker
            filterLine
            content
            footer
        }
        .task(id: "\(store.area)-\(alerts.visibleAlerts.count)") {          // a área à vista por 2 s: as notícias dela contam como vistas (sem precisar passar o mouse em cada linha)
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { alerts.markAreaSeen(store.area) }
        }
        .onAppear { store.setTabVisible(true) }
        .onDisappear { store.setTabVisible(false) }
    }

    // MARK: seletor

    private var areaPicker: some View {
        HStack(spacing: 3) {
            ForEach(CIArea.allCases, id: \.self) { area in
                let on = store.area == area
                let attention = CIPresentation.areaAttention(alerts.visibleAlerts, area: area)
                Button { store.area = area } label: {
                    HStack(spacing: 5) {
                        Text(area.title)
                        if let a = attention {          // contagem em etiqueta: vermelha se há erro, âmbar nos demais
                            Text("\(a.count)").font(.system(size: Typo.caption, weight: .bold, design: .rounded)).foregroundStyle(a.tone == .bad ? Color.white : Color.black.opacity(0.85))
                                .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 15).background(a.tone == .bad ? Color.bad : Color.warn, in: Capsule())
                                .accessibilityLabel("\(a.count) aviso\(a.count > 1 ? "s" : "")")
                        }
                    }
                    .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().foregroundStyle(on ? .black : .white.opacity(Ink.secondary))
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(on ? Color.white : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card)).contentShape(Rectangle())
                }.buttonStyle(.plain).pointerCursor()
                .selectOnHover(isOn: on) { store.area = area }          // como as abas da pílula: só passar o mouse
            }
        }
    }

    /// A linha do filtro, sempre no mesmo lugar nas três áreas: o botão "Só meus" e, ao lado, o que ele faz na área à vista.
    private var filterLine: some View {
        HStack(spacing: 8) {
            onlyMineButton
            Text(filterHint).font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var filterHint: String {
        switch store.area {
        case .board: return "itens no seu nome"
        case .prs: return "PRs seus e pedidos a você"
        case .pipelines: return "sempre só as suas execuções"          // Pipelines já mostra só as execuções que você disparou
        }
    }

    /// "Só meus": o que é meu (atribuído a mim no Board; os meus PRs e os pedidos a mim nos PRs). Em Pipelines fica ligado e travado. Fica guardado nos Ajustes.
    private var onlyMineButton: some View {
        let locked = store.area == .pipelines
        let on = prefs.settings.ciOnlyMine || locked
        return Button { if !locked { prefs.settings.ciOnlyMine.toggle() } } label: {
            HStack(spacing: 4) {
                Image(systemName: on ? "person.fill" : "person").font(.system(size: 10, weight: .semibold))
                Text("Só meus").lineLimit(1)
            }
            .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().foregroundStyle(locked ? .white.opacity(Ink.secondary) : (on ? .black : .white.opacity(Ink.secondary)))
            .padding(.horizontal, 9).frame(height: 24)
            .background(locked ? Color.white.opacity(0.14) : (on ? Color.white : Color.white.opacity(0.07)), in: RoundedRectangle(cornerRadius: Radius.card)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerCursor().disabled(locked).help(locked ? "Pipelines só mostra as suas" : "")
        .accessibilityLabel("Só meus").accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint("Mostra só o que é seu: atribuído a você ou esperando a sua revisão")
    }

    // MARK: conteúdo

    @ViewBuilder private var content: some View {
        switch store.state {
        case .idle, .loading(previous: nil):
            message("Consultando o Azure DevOps…", spinner: true)
        case .failed(let e, previous: nil):
            message(e.message, retry: true)
        default:
            if let snap = store.snapshot { areaList(snap) }
        }
    }

    private func areaList(_ snap: CISnapshot) -> some View {
        GeometryReader { g in areaScroll(snap).environment(\.hoverClip, g.frame(in: .named(HoverField.space))) }          // linha rolada para fora não "sente" o mouse
    }

    private func areaScroll(_ snap: CISnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if case .failed(let e, _) = store.state { notice(e.message) }
                let mine = CIPresentation.panelAlerts(alerts.visibleAlerts, area: store.area)
                if !mine.isEmpty {
                    header("Avisos", mine.count)
                    ForEach(mine) { a in CIAlertRow(alert: a, dismiss: { alerts.dismiss(a.id) }) }
                }
                switch store.area {
                case .prs: prsArea(snap)
                case .pipelines: pipelinesArea(snap)
                case .board: boardArea(snap)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: PRs

    @ViewBuilder private func prsArea(_ snap: CISnapshot) -> some View {
        let now = Date()
        let lists = CIPresentation.reviewLists(snap)
        header("Meus PRs", snap.myPullRequests.count)
        if snap.myPullRequests.isEmpty { empty("Nenhum PR seu aberto.") }
        ForEach(snap.myPullRequests) { pr in
            let b = CIPresentation.myPullRequestBadge(pr)
            row(tone: b.tone, title: "#\(pr.number) \(pr.title)", subtitle: "\(pr.repo) · \(pr.sourceBranch) → \(pr.targetBranch)", meta: CIPresentation.age(pr.activityAt, now: now), badge: b, url: pr.url)
        }
        header(snap.board == nil ? "Para revisar" : "Para revisar · no Code Review", lists.primary.count)
        if lists.primary.isEmpty { empty("Nenhum PR em revisão esperando você.") }
        ForEach(lists.primary) { pr in
            row(tone: .info, title: "#\(pr.number) \(pr.title)", subtitle: "\(pr.repo) · \(pr.author) · \(CIPresentation.age(pr.createdAt, now: now))",
                badge: CIPresentation.reviewBadge(pr, now: now), url: pr.url)
        }
        if prefs.settings.ciOnlyMine {
            if !lists.others.isEmpty { empty("\(lists.others.count) pedido(s) de outras pessoas ocultos pelo \"Só meus\".") }
        } else if !lists.others.isEmpty {
            toggleRow(showOtherReviews ? "esconder outros pedidos" : "outros pedidos · \(lists.others.count) ▸") { showOtherReviews.toggle() }
            if showOtherReviews {
                ForEach(lists.others) { pr in
                    row(tone: .neutral, title: "#\(pr.number) \(pr.title)", subtitle: "\(pr.repo) · \(pr.author) · \(CIPresentation.age(pr.createdAt, now: now))",
                        badge: CIPresentation.reviewBadge(pr, now: now), url: pr.url)
                }
            }
        }
    }

    // MARK: Pipelines

    @ViewBuilder private func pipelinesArea(_ snap: CISnapshot) -> some View {
        let now = Date()
        let view = CIPresentation.pipelineView(snap, now: now, okWindow: Double(Preferences.shared.settings.ciRunsOkHours) * 3_600)
        header("Pedem atenção", view.attention.count)
        if view.attention.isEmpty { empty("Nenhuma execução falhando ou em andamento.") }
        ForEach(view.attention.prefix(Self.runsShown)) { runRow($0, now: now) }
        if !view.recentOK.isEmpty {
            header("OK nas últimas \(Preferences.shared.settings.ciRunsOkHours) h", view.recentOK.count)
            ForEach(view.recentOK.prefix(Self.runsShown)) { runRow($0, now: now) }
        }
        let reviewBuilds = (snap.board?.reviewItems ?? []).flatMap { item in item.linkedPRs.filter(\.waitsForMyReview).compactMap { pr in item.latestBuilds[pr.id].map { (pr, $0) } } }
        if snap.board != nil, !reviewBuilds.isEmpty {
            header("Dos PRs que eu revisarei", reviewBuilds.count)
            ForEach(reviewBuilds, id: \.0.id) { pr, run in
                row(tone: CIPresentation.runTone(run.state), title: "#\(pr.number) \(pr.title)",
                    subtitle: "\(pr.repo) · build \(run.state.label) · \(CIPresentation.age(run.finishedAt ?? run.queuedAt, now: now))",
                    badge: CIBadge(text: run.state.label, tone: CIPresentation.runTone(run.state)), url: pr.url)
            }
        }
        if view.hidden > 0 { empty("\(view.hidden) execução(ões) antiga(s) ou de PRs já fechados ocultas.") }
    }

    private func runRow(_ run: PipelineRunSummary, now: Date) -> some View {
        row(tone: CIPresentation.runTone(run.state), title: "\(run.definition) · \(run.branch)",
            subtitle: "\(run.repo) · \(run.shortLabel) · \(CIPresentation.age(run.finishedAt ?? run.queuedAt, now: now))",
            badge: CIBadge(text: run.state.label, tone: CIPresentation.runTone(run.state)), url: run.url)
    }

    // MARK: Board

    @ViewBuilder private func boardArea(_ snap: CISnapshot) -> some View {
        if let board = snap.board {
            let now = Date()
            let settings = BoardSettings(prefs.settings), onlyMine = prefs.settings.ciOnlyMine
            let layout = CIPresentation.boardLayout(board, settings: settings, onlyMine: onlyMine)
            if !onlyMine { stageChips(board, settings: settings) }
            if layout.groups.isEmpty && layout.parked.isEmpty { empty(onlyMine ? "Nenhum item seu em andamento." : "Nenhum item nas etapas escolhidas.") }
            ForEach(layout.groups, id: \.title) { group in
                header(group.title, group.items.count)
                ForEach(group.items) { itemRow($0, now: now, settings: settings) }
            }
            if !layout.parked.isEmpty {
                toggleRow(showResolved ? "esconder resolvidos" : "\(layout.parked.count) em \(settings.resolvedStates.joined(separator: ", ")) ▸") { showResolved.toggle() }
                if showResolved { ForEach(layout.parked) { itemRow($0, now: now, settings: settings) } }
            }
            if layout.hiddenOthers > 0 { empty("\(layout.hiddenOthers) item(ns) de outras pessoas ocultos pelo \"Só meus\".") }
        } else {
            empty("O board ainda não foi lido ou está indisponível. Confira o login do `az` e o time nos Ajustes.")
        }
    }

    /// Em "Todos": as etapas do time que a consulta traz. Marcar ou desmarcar muda a escolha dos Ajustes e lê o board de novo.
    private func stageChips(_ board: BoardSnapshot, settings: BoardSettings) -> some View {
        let choices = board.stageChoices(order: board.stageOrder(manual: settings.stageOrder), chosen: settings.teamStages)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(choices, id: \.self) { name in
                    let on = settings.teamStages.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
                    Button { toggleTeamStage(name, current: settings.teamStages) } label: {
                        Text(name).font(.system(size: Typo.meta)).monospacedDigit().lineLimit(1)
                            .foregroundStyle(on ? .black : .white.opacity(Ink.secondary)).padding(.horizontal, 8).frame(height: 22)
                            .background(on ? Color.white : Color.white.opacity(0.07), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).pointerCursor().accessibilityAddTraits(on ? .isSelected : []).accessibilityLabel("Etapa \(name)")
                }
            }.padding(.horizontal, 4)
        }.padding(.top, 4)
    }

    private func toggleTeamStage(_ name: String, current: [String]) {
        var list = current
        if let i = list.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { list.remove(at: i) } else { list.append(name) }
        prefs.settings.ciTodosStages = list.joined(separator: ", ")
        Task { await store.refresh(force: true) }
    }

    private func itemRow(_ item: WorkItemSummary, now: Date, settings: BoardSettings) -> some View {
        let level = CIPresentation.staleLevel(item, now: now, settings: settings)
        let badge = CIPresentation.markedBadge(CIPresentation.itemBadge(item, now: now, settings: settings), marker: CIPresentation.itemMarkers(alerts.visibleAlerts)[item.number])
        let open = expandedItems.contains(item.number)
        let since = CIPresentation.age(item.stateChangedAt, now: now)
        let owner = item.assignedToMe ? nil : (item.assignedTo ?? "sem responsável")
        let detail = [item.type, owner, since == "agora" ? since : "\(since) nesta etapa", item.linkedPRCount > 0 ? "\(item.linkedPRCount) PR\(item.linkedPRCount > 1 ? "s" : "")" : nil].compactMap { $0 }.joined(separator: " · ")
        return VStack(spacing: 0) {
            CIRow(tone: item.needsMyReview ? .warn : (level == .none ? .neutral : CIPresentation.staleTone(level)), title: "#\(item.number) \(item.title)",
                  subtitle: detail, badge: badge, url: item.url, onOpen: { alerts.dismissItem(item.number) },
                  highlight: item.assignedToMe,
                  onSeen: CIPresentation.itemMarkers(alerts.visibleAlerts)[item.number] == nil ? nil : { alerts.dismissItem(item.number) },          // "novo" e "você revisa" saem ao ver (1,5 s com o mouse) ou pelo menu
                  reserveToggleSpace: true, trailingToggle: item.linkedPRs.isEmpty ? nil : (open, { if open { expandedItems.remove(item.number) } else { expandedItems.insert(item.number) } }))
            if open {
                ForEach(item.linkedPRs) { pr in
                    let build = item.latestBuilds[pr.id]
                    CIRow(tone: pr.waitsForMyReview ? .warn : .neutral, title: "#\(pr.number) \(pr.title)", subtitle: CIPresentation.linkedPullRequestLine(pr, build: build),
                          badge: build.map { CIBadge(text: $0.state.label, tone: CIPresentation.runTone($0.state)) } ?? CIBadge(text: pr.repo, tone: .neutral), url: pr.url, indent: true)
                }
            }
        }
    }

    private func header(_ title: String, _ count: Int) -> some View {
        Text("\(title) · \(count)").font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit().tracking(0.8).textCase(.uppercase)
            .foregroundStyle(.white.opacity(Ink.tertiary)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10).padding(.bottom, 4).padding(.leading, 4)
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).padding(.leading, 4).padding(.bottom, 4)
    }

    private func toggleRow(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).padding(.leading, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).pointerCursor()
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.meta)).foregroundStyle(Color.warn).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card)).padding(.bottom, 4)
    }

    private func row(tone: CITone, title: String, subtitle: String, meta: String? = nil, badge: CIBadge, url: URL?) -> some View {
        let pending = alerts.visibleAlerts.filter { $0.url != nil && $0.url == url }          // avisos ainda não vistos desta linha
        return CIRow(tone: tone, title: title, subtitle: subtitle, badge: badge, url: url, meta: meta,
                     onSeen: pending.isEmpty ? nil : { pending.forEach { alerts.dismiss($0.id) } }, emphasizeBad: !pending.isEmpty)
    }

    private func message(_ text: String, spinner: Bool = false, retry: Bool = false) -> some View {
        VStack(spacing: 10) {
            if spinner { ProgressView().controlSize(.small).tint(.white) }
            Text(text).font(.system(size: Typo.title)).foregroundStyle(.white.opacity(Ink.secondary)).multilineTextAlignment(.center)
            if retry {
                Button("Tentar de novo") { Task { await store.refresh(force: true) } }.buttonStyle(.plain).pointerCursor()
                    .font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.card))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 20)
    }

    private var footer: some View {
        HStack {
            Text(footerText).font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            Spacer()
            Button { Task { await store.refresh(force: true) } } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).frame(width: 22, height: 18).contentShape(Rectangle())
            }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Atualizar agora")
        }
        .frame(height: 18)
    }

    private var footerText: String {
        guard let s = store.snapshot, s.fetchedAt > .distantPast else { return "Azure DevOps · só leitura" }
        return "Azure DevOps · só leitura · atualizado \(CIPresentation.age(s.fetchedAt, now: Date()))"
    }
}

private struct CIRow: View {
    let tone: CITone, title: String, subtitle: String, badge: CIBadge?, url: URL?
    var meta: String? = nil                   // a idade da atividade: sempre inteira à direita do subtítulo, que é o que é cortado
    var onOpen: (() -> Void)? = nil           // abrir a linha também marca o aviso dela como visto
    var highlight = false
    var indent = false
    var onSeen: (() -> Void)? = nil           // marcar como visto (botão direito): o destaque some até a causa voltar
    var emphasizeBad = false                  // PRs e pipelines: a linha com problema ganha fundo e faixa vermelhos, para se achar de relance
    var reserveToggleSpace = false            // linhas sem seta guardam o lugar dela: a etiqueta fica alinhada com as que têm
    var trailingToggle: (open: Bool, toggle: () -> Void)?
    @State private var hovering = false
    @State private var dwell: Task<Void, Never>?
    @State private var copied = false

    private func open() { onOpen?(); if let url { NSWorkspace.shared.open(url) } }

    /// Copia o mesmo endereço que a linha abriria, sem abrir o navegador nem marcar o aviso como visto.
    private func copyButton(_ url: URL) -> some View {
        Button {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .milliseconds(1500)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(copied ? Color.ok : .white.opacity(0.65)).frame(width: 24, height: 24)
                .background(copied ? Color.ok.opacity(0.2) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control)).contentShape(Rectangle())
        }.buttonStyle(.plain).pointerCursor().help("Copiar link").accessibilityLabel("Copiar link")
    }

    private var rowFill: Color {
        if emphasizeBad && tone == .bad { return Color.bad.opacity(hovering ? 0.22 : 0.13) }
        return highlight ? Color.white.opacity(hovering ? 0.11 : 0.06) : Color.white.opacity(hovering ? 0.09 : 0)
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 9) {
                    Circle().fill(tone.color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: Typo.title, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(subtitle).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1).truncationMode(.middle)
                            if let meta { Text(meta).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1).fixedSize().layoutPriority(1) }
                        }
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain).pointerCursor()
            if let url, hovering || copied { copyButton(url) }          // só no hover: a linha parada fica limpa
            if let badge {
                Button(action: open) {
                    Text(badge.text).font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().foregroundStyle(badge.tone.color)
                        .padding(.horizontal, 7).frame(height: 20).background(badge.tone.color.opacity(0.14), in: Capsule()).fixedSize()
                }.buttonStyle(.plain).pointerCursor()
            }
            if let t = trailingToggle {
                Button(action: t.toggle) {
                    Image(systemName: t.open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.55)).frame(width: 22, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).pointerCursor().accessibilityLabel(t.open ? "Esconder os PRs" : "Mostrar os PRs ligados")
            } else if reserveToggleSpace {
                Color.clear.frame(width: 22, height: 30)
            }
        }
        .padding(.leading, indent ? 26 : 8).padding(.trailing, 6).frame(height: 44)
        .background(rowFill, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(alignment: .leading) { if emphasizeBad && tone == .bad { Capsule().fill(Color.bad).frame(width: 3, height: 26).offset(x: 1) } }
        .hoverTracking { hovering = $0 }.animation(.easeOut(duration: 0.12), value: hovering)          // a posição do mouse do controlador: a pílula nunca é o app ativo, e o onHover nativo não chega
        .onChange(of: hovering) { _, on in
            // 1,5 s com o mouse em cima de uma linha com aviso: você viu, a marca some (como a conclusão não vista da lista de Agentes).
            dwell?.cancel()
            if on, let onSeen { dwell = Task { try? await Task.sleep(for: .milliseconds(1500)); if !Task.isCancelled { onSeen() } } }
        }
        .onDisappear { dwell?.cancel() }
        .contextMenu { if let onSeen { Button("Marcar como visto", systemImage: "eye", action: onSeen) } }
        .help(url == nil ? "" : "Abrir no navegador").accessibilityElement(children: .contain).accessibilityLabel(badge.map { "\(title), \($0.text)" } ?? title)
    }
}

/// Um aviso de CI na aba: clicar abre no navegador; o ✕ dispensa (volta só se a causa sumir e voltar).
private struct CIAlertRow: View {
    let alert: CIAlert
    let dismiss: () -> Void
    @State private var hovering = false

    private var tone: CITone { alert.state == .error ? .bad : (alert.state == .done ? .ok : .warn) }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: alert.kind.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tone.color).frame(width: 16)
            Button { if let url = alert.url { NSWorkspace.shared.open(url) } } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(alert.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(alert.detail).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).pointerCursor()
            Button(action: dismiss) {
                HStack(spacing: 4) {
                    Image(systemName: "eye").font(.system(size: 10, weight: .semibold))
                    Text("Visto").font(.system(size: Typo.meta, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(hovering ? Ink.primary : Ink.secondary)).padding(.horizontal, 8).frame(height: 24)
                .background(Color.white.opacity(hovering ? 0.16 : 0.08), in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).pointerCursor().onHover { hovering = $0 }.help("Marcar como visto: some até a causa sumir e voltar").accessibilityLabel("Marcar este aviso como visto")
        }
        .padding(.horizontal, 8).frame(height: 46)
        .background(tone.color.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card))
        .padding(.bottom, 3)
        .accessibilityElement(children: .contain)
    }
}

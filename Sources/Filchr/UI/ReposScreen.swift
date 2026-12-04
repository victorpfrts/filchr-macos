import SwiftUI

/// A tela Repos no app (desenho B de 2026-11-19): abas finas (Board, PRs, Pipelines), o seletor Meus | Time e, no Board, uma coluna por etapa
/// com cartões pequenos (filete na cor do tipo no Azure), como o board do Azure, mas só com o que é seu. PRs e Pipelines em painéis de linhas
/// planas, como no notch. Só leitura; clicar abre no navegador.
struct ReposScreen: View {
    @ObservedObject var store: CIStore
    @ObservedObject var alerts: CIAlertSource
    @ObservedObject private var prefs = Preferences.shared
    @State private var showOtherReviews = false
    @State private var showResolved = false
    private static let runsShown = 8

    var body: some View {
        VStack(spacing: 8) {
            topBar
            content
            footer
        }
        .task(id: "\(store.area)-\(alerts.visibleAlerts.count)") {          // a área à vista por 2 s: as notícias dela contam como vistas
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { alerts.markAreaSeen(store.area) }
        }
        .onAppear { store.setTabVisible(true) }
        .onDisappear { store.setTabVisible(false) }
    }

    // MARK: barra de cima

    private var topBar: some View {
        HStack(spacing: 4) {
            ForEach(CIArea.allCases, id: \.self) { area in ReposTab(area: area, count: count(area), selected: store.area == area) { store.area = area } }
            Spacer(minLength: 8)
            if store.area != .pipelines {
                ReposSegment(options: ["Meus", "Time"], selected: prefs.settings.ciOnlyMine ? 0 : 1) { prefs.settings.ciOnlyMine = ($0 == 0) }
                if !prefs.settings.ciOnlyMine, store.area == .board, let board = store.snapshot?.board { stagesMenu(board) }
            }
            HoverGlyphButton(symbol: "arrow.clockwise", size: 10, frame: 24, label: "Atualizar agora") { Task { await store.refresh(force: true) } }
        }
    }

    /// O número ao lado da aba: itens do board no seu nome, PRs que pedem você (CI falho, revisão); Pipelines sem número.
    private func count(_ area: CIArea) -> ReposTab.Count? {
        guard let snap = store.snapshot else { return nil }
        switch area {
        case .board:
            let layout = CIPresentation.boardLayout(snap.board ?? BoardSnapshot(), settings: BoardSettings(prefs.settings), onlyMine: prefs.settings.ciOnlyMine)
            let n = layout.groups.reduce(0) { $0 + $1.items.count }
            return n == 0 ? nil : .init(n: n, bad: false)
        case .prs:
            let bad = snap.myPullRequests.filter { CIPresentation.myPullRequestBadge($0).tone == .bad }.count
            let n = snap.myPullRequests.count + CIPresentation.reviewLists(snap).primary.count
            return n == 0 ? nil : .init(n: bad > 0 ? bad : n, bad: bad > 0)
        case .pipelines: return nil
        }
    }

    /// "Etapas ▾": em "Time", marcar ou desmarcar as etapas do time (muda a escolha dos Ajustes e lê o board de novo).
    private func stagesMenu(_ board: BoardSnapshot) -> some View {
        let settings = BoardSettings(prefs.settings)
        let choices = board.stageChoices(order: board.stageOrder(manual: settings.stageOrder), chosen: settings.teamStages)
        return Menu {
            ForEach(choices, id: \.self) { name in
                let on = settings.teamStages.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
                Button { toggleTeamStage(name, current: settings.teamStages) } label: { Label(name, systemImage: on ? "checkmark" : "") }
            }
        } label: {
            Text("Etapas ▾").font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink2).padding(.horizontal, 9).frame(height: 24)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func toggleTeamStage(_ name: String, current: [String]) {
        var list = current
        if let i = list.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { list.remove(at: i) } else { list.append(name) }
        prefs.settings.ciTodosStages = list.joined(separator: ", ")
        Task { await store.refresh(force: true) }
    }

    // MARK: conteúdo

    @ViewBuilder private var content: some View {
        switch store.state {
        case .idle, .loading(previous: nil): message("Consultando o Azure DevOps…", spinner: true)
        case .failed(let e, previous: nil): message(e.message, retry: true)
        default:
            if let snap = store.snapshot {
                VStack(spacing: 6) {
                    if case .failed(let e, _) = store.state { notice(e.message) }
                    switch store.area {
                    case .board: boardArea(snap)
                    case .prs: scroll { prsArea(snap) }
                    case .pipelines: scroll { pipelinesArea(snap) }
                    }
                }
            }
        }
    }

    private func scroll<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView { VStack(spacing: 8) { content() } }.scrollIndicators(.hidden)
    }

    // MARK: Board

    @ViewBuilder private func boardArea(_ snap: CISnapshot) -> some View {
        if let board = snap.board {
            let now = Date(), settings = BoardSettings(prefs.settings), onlyMine = prefs.settings.ciOnlyMine
            let layout = CIPresentation.boardLayout(board, settings: settings, onlyMine: onlyMine)
            if layout.groups.isEmpty && layout.parked.isEmpty {
                message(onlyMine ? "Nenhum item seu em andamento." : "Nenhum item nas etapas escolhidas.")
            } else {
                let columns = Self.columns(board: board, layout: layout, settings: settings) + (showResolved && !layout.parked.isEmpty ? [("Resolvidos", layout.parked)] : [])
                BoardColumns(columns: columns, now: now, settings: settings, typeColors: board.typeColors, alerts: alerts)
                if !layout.parked.isEmpty {
                    ReposToggle(text: showResolved ? "esconder resolvidos" : "\(layout.parked.count) em \(settings.resolvedStates.joined(separator: ", ")) ▸") { showResolved.toggle() }
                }
                if layout.hiddenOthers > 0 { Text("\(layout.hiddenOthers) item(ns) de outras pessoas ocultos pelo \"Meus\".").font(.system(size: Typo.caption)).foregroundStyle(Color.ink3).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6) }
            }
        } else {
            message("O board ainda não foi lido ou está indisponível. Confira o login do `az` e o time nos Ajustes.")
        }
    }

    /// As colunas do board: as etapas "em andamento" do fluxo do Azure, na ordem, mesmo vazias (o board mostra onde cada coisa está e o que falta),
    /// mais qualquer etapa com item. Os resolvidos ficam de fora (têm o recolhido). Sem o fluxo lido, só as etapas com item.
    static func columns(board: BoardSnapshot, layout: CIPresentation.BoardLayout, settings: BoardSettings) -> [(String, [WorkItemSummary])] {
        var category: [String: StateCategory] = [:]
        for state in board.flows.values.flatMap({ $0 }) { category[state.name.lowercased()] = state.category }
        let byTitle = Dictionary(layout.groups.map { ($0.title.lowercased(), $0.items) }, uniquingKeysWith: { a, _ in a })
        var out: [(String, [WorkItemSummary])] = [], used = Set<String>()
        for name in board.stageOrder(manual: settings.stageOrder) {
            let key = name.lowercased()
            let items = byTitle[key] ?? []
            if items.isEmpty && category[key] != .inProgress { continue }
            if items.isEmpty && settings.resolvedStates.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { continue }
            out.append((name, items)); used.insert(key)
        }
        for g in layout.groups where !used.contains(g.title.lowercased()) { out.append((g.title, g.items)) }          // "Outros" e o que o fluxo não conhecia
        return out
    }

    // MARK: PRs

    @ViewBuilder private func prsArea(_ snap: CISnapshot) -> some View {
        let now = Date(), lists = CIPresentation.reviewLists(snap)
        ReposPanel(title: "Meus PRs · \(snap.myPullRequests.count)", trailing: "com atividade em 7 dias") {
            if snap.myPullRequests.isEmpty { ReposEmpty(text: "Nenhum PR seu aberto.") }
            ForEach(snap.myPullRequests) { pr in
                let b = CIPresentation.myPullRequestBadge(pr)
                prRow(pr, who: "\(pr.repo) → \(pr.targetBranch)", badge: b, age: pr.activityAt, now: now)
            }
        }
        ReposPanel(title: (snap.board == nil ? "Para revisar" : "Para revisar · no Code Review") + " · \(lists.primary.count)") {
            if lists.primary.isEmpty { ReposEmpty(text: "Nenhum PR em revisão esperando você.") }
            ForEach(lists.primary) { pr in prRow(pr, who: pr.author, badge: CIPresentation.reviewBadge(pr, now: now), age: pr.createdAt, now: now, review: true) }
            if !prefs.settings.ciOnlyMine, !lists.others.isEmpty {
                ReposToggle(text: showOtherReviews ? "esconder outros pedidos" : "outros pedidos · \(lists.others.count) ▸") { showOtherReviews.toggle() }
                if showOtherReviews { ForEach(lists.others) { pr in prRow(pr, who: pr.author, badge: CIPresentation.reviewBadge(pr, now: now), age: pr.createdAt, now: now, review: true) } }
            }
        }
        if prefs.settings.ciOnlyMine, !lists.others.isEmpty {
            Text("\(lists.others.count) pedido(s) de outras pessoas ocultos pelo \"Meus\".").font(.system(size: Typo.caption)).foregroundStyle(Color.ink3).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
        }
    }

    private func prRow(_ pr: PullRequestSummary, who: String, badge: CIBadge, age: Date, now: Date, review: Bool = false) -> some View {
        let pending = alerts.visibleAlerts.filter { $0.url != nil && $0.url == pr.url }          // avisos ainda não vistos desta linha
        return ReposRow(tone: review ? .warn : badge.tone, number: "PR #\(pr.number)", title: pr.title, who: who, why: badge.text, whyTone: badge.tone,
                        age: CIPresentation.age(age, now: now), url: pr.url, emphasizeBad: !pending.isEmpty,
                        onSeen: pending.isEmpty ? nil : { pending.forEach { alerts.dismiss($0.id) } })
    }

    // MARK: Pipelines

    @ViewBuilder private func pipelinesArea(_ snap: CISnapshot) -> some View {
        let now = Date()
        let view = CIPresentation.pipelineView(snap, now: now, okWindow: Double(Preferences.shared.settings.ciRunsOkHours) * 3_600)
        ReposPanel(title: "Pedem atenção · \(view.attention.count)") {
            if view.attention.isEmpty { ReposEmpty(text: "Nenhuma execução falhando ou em andamento.") }
            ForEach(view.attention.prefix(Self.runsShown)) { runRow($0, now: now) }
        }
        if !view.recentOK.isEmpty {
            ReposPanel(title: "OK nas últimas \(Preferences.shared.settings.ciRunsOkHours) h · \(view.recentOK.count)") {
                ForEach(view.recentOK.prefix(Self.runsShown)) { runRow($0, now: now) }
            }
        }
        let reviewBuilds = (snap.board?.reviewItems ?? []).flatMap { item in item.linkedPRs.filter(\.waitsForMyReview).compactMap { pr in item.latestBuilds[pr.id].map { (pr, $0) } } }
        if snap.board != nil, !reviewBuilds.isEmpty {
            ReposPanel(title: "Dos PRs que eu revisarei · \(reviewBuilds.count)") {
                ForEach(reviewBuilds, id: \.0.id) { pr, run in
                    ReposRow(tone: CIPresentation.runTone(run.state), number: "PR #\(pr.number)", title: pr.title, who: pr.repo, why: run.state.label, whyTone: CIPresentation.runTone(run.state),
                             age: CIPresentation.age(run.finishedAt ?? run.queuedAt, now: now), url: pr.url)
                }
            }
        }
        if view.hidden > 0 { ReposEmpty(text: "\(view.hidden) execução(ões) antiga(s) ou de PRs já fechados ocultas.") }
    }

    private func runRow(_ run: PipelineRunSummary, now: Date) -> some View {
        ReposRow(tone: CIPresentation.runTone(run.state), number: run.definition, title: run.branch, who: run.repo, why: run.state.label, whyTone: CIPresentation.runTone(run.state),
                 age: CIPresentation.age(run.finishedAt ?? run.queuedAt, now: now), url: run.url)
    }

    // MARK: peças

    private func notice(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.meta)).foregroundStyle(Color.warn).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private func message(_ text: String, spinner: Bool = false, retry: Bool = false) -> some View {
        VStack(spacing: 10) {
            if spinner { ProgressView().controlSize(.small).tint(.white) }
            Text(text).font(.system(size: Typo.title)).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            if retry { HoverLink(text: "Tentar de novo", size: Typo.meta) { Task { await store.refresh(force: true) } } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 20)
    }

    private var footer: some View {
        let text: String = {
            guard let s = store.snapshot, s.fetchedAt > .distantPast else { return "Azure DevOps · só leitura" }
            return "Azure DevOps · só leitura · atualizado \(CIPresentation.age(s.fetchedAt, now: Date()))"
        }()
        return HStack { Text(text).font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(Color.ink3).lineLimit(1); Spacer() }.frame(height: 18).padding(.leading, 4)
    }
}

// MARK: - peças da tela

/// Uma aba fina: o nome e o número (vermelho se há erro). A escolhida ganha fundo; não troca só de passar o mouse.
struct ReposTab: View {
    struct Count: Equatable { let n: Int; let bad: Bool }
    let area: CIArea
    let count: Count?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(area.title).font(.system(size: Typo.meta, weight: selected ? .semibold : .medium)).foregroundStyle(selected ? Color.ink1 : Color.ink2)
                if let count { Text("\(count.n)").font(.system(size: Typo.caption, weight: .medium)).monospacedDigit().foregroundStyle(count.bad ? Color.bad : Color.ink3) }
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(selected ? Color.white.opacity(0.1) : (hovering ? Color.white.opacity(0.06) : .clear), in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverTracking(pointer: true) { hovering = $0 }.animation(Hover.ease, value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// O seletor "Meus | Time": dois lados, o escolhido com fundo.
struct ReposSegment: View {
    let options: [String]
    let selected: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, name in
                Button { choose(i) } label: {
                    Text(name).font(.system(size: Typo.meta, weight: i == selected ? .semibold : .medium)).foregroundStyle(i == selected ? Color.ink1 : Color.ink3)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(i == selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.control)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor().accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
        .padding(2).background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.control + 2))
    }
}

/// Um painel de linhas, como no notch: o título pequeno em cima (e uma nota à direita) e as linhas embaixo.
struct ReposPanel<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: UnifiedMetrics.rowGap) {
            HStack {
                Text(title).font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink2)
                Spacer(minLength: 6)
                if let trailing { Text(trailing).font(.system(size: Typo.caption)).foregroundStyle(Color.ink3) }
            }
            .padding(.horizontal, 6).frame(height: UnifiedMetrics.panelTitle)
            content()
        }
        .padding(UnifiedMetrics.panelPad)
        .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
    }
}

struct ReposEmpty: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.emptyRow)
    }
}

struct ReposToggle: View {
    let text: String
    let action: () -> Void
    var body: some View { HoverLink(text: text, size: Typo.meta, action: action).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: 24) }
}

/// Uma linha plana (30 pt): o filete na cor do estado, o número e o título, quem, o motivo em palavra colorida e a idade. Clicar abre; no hover, copiar o link.
struct ReposRow: View {
    let tone: CITone
    let number: String
    let title: String
    var who: String? = nil
    var why: String? = nil
    var whyTone: CITone = .neutral
    let age: String
    let url: URL?
    var emphasizeBad = false                      // há um aviso não visto nesta linha: fundo vermelho até ver
    var onSeen: (() -> Void)? = nil
    @State private var hovering = false
    @State private var copied = false
    @State private var dwell: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5).fill(tone == .neutral ? Color.white.opacity(0.25) : tone.color).frame(width: 3, height: 16)
            Button { if let url { NSWorkspace.shared.open(url) } } label: {
                HStack(spacing: 6) {
                    (Text(number + " ").foregroundStyle(Color.ink2) + Text(title).foregroundStyle(Color.ink1)).font(.system(size: Typo.body)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 6)
                    if let who { Text(who).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1).frame(maxWidth: 160, alignment: .trailing) }
                    if let why { Text(why).font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(whyTone == .neutral ? Color.ink3 : whyTone.color).fixedSize() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(url == nil ? "" : "Abrir no navegador")
            if let url { HoverGlyphButton(symbol: copied ? "checkmark" : "doc.on.doc", size: 10, frame: 22, label: "Copiar link") { copy(url) }.opacity(hovering || copied ? 1 : 0).allowsHitTesting(hovering || copied) }
            Text(age).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(Color.ink3).frame(minWidth: 34, alignment: .trailing)
        }
        .padding(.horizontal, 6).frame(height: UnifiedMetrics.azureRow)
        .background(emphasizeBad ? Color.bad.opacity(hovering ? 0.22 : 0.13) : Color.white.opacity(hovering ? Hover.rowFill : 0), in: RoundedRectangle(cornerRadius: Radius.control))
        .hoverTracking { hovering = $0 }.animation(Hover.ease, value: hovering)
        .onChange(of: hovering) { _, on in
            dwell?.cancel()
            if on, let onSeen { dwell = Task { try? await Task.sleep(for: .milliseconds(1500)); if !Task.isCancelled { onSeen() } } }
        }
        .onDisappear { dwell?.cancel() }
        .contextMenu {
            if let url { Button("Copiar o link", systemImage: "doc.on.doc") { copy(url) } }
            if let onSeen { Button("Marcar como visto", systemImage: "checkmark", action: onSeen) }
        }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .milliseconds(1500)); copied = false }
    }
}

/// O board em colunas: uma por etapa, na ordem do fluxo, cada uma com a lista de cartões que rola. Com mais colunas do que cabem, rola de lado.
struct BoardColumns: View {
    let columns: [(String, [WorkItemSummary])]
    let now: Date
    let settings: BoardSettings
    let typeColors: [String: String]
    @ObservedObject var alerts: CIAlertSource
    static let minWidth: CGFloat = 220
    static let maxWidth: CGFloat = 340          // uma coluna sozinha não vira uma lista esticada

    var body: some View {
        GeometryReader { g in
            let gap: CGFloat = 8
            let fit = (g.size.width - gap * CGFloat(max(0, columns.count - 1))) / CGFloat(max(1, columns.count))
            let width = min(Self.maxWidth, max(Self.minWidth, fit))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, col in
                        BoardColumn(title: col.0, items: col.1, now: now, settings: settings, typeColors: typeColors, alerts: alerts).frame(width: width, height: g.size.height)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct BoardColumn: View {
    let title: String
    let items: [WorkItemSummary]
    let now: Date
    let settings: BoardSettings
    let typeColors: [String: String]
    @ObservedObject var alerts: CIAlertSource

    var body: some View {
        VStack(spacing: 0) {
            Text("\(title) · \(items.count)").font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).frame(height: UnifiedMetrics.panelTitle)
            if items.isEmpty {
                Text("Nada aqui").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.emptyRow)
            }
            ScrollView {
                VStack(spacing: 6) {
                    let markers = CIPresentation.itemMarkers(alerts.visibleAlerts)
                    ForEach(items) { item in
                        BoardCard(item: item, now: now, settings: settings, marker: markers[item.number],
                                  tint: AzureTypeColor.hex(project: item.project, type: item.type, colors: typeColors).flatMap(AzureTypeColor.color(hex:)) ?? Color.ink3) { alerts.dismissItem(item.number) }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(UnifiedMetrics.panelPad)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
    }
}

/// Um cartão do board: o título inteiro (até 3 linhas), embaixo o número, o responsável (se não é você), o PR, o motivo e há quanto tempo está na etapa.
struct BoardCard: View {
    let item: WorkItemSummary
    let now: Date
    let settings: BoardSettings
    let marker: CIPresentation.ItemMarker?
    let tint: Color
    let seen: () -> Void
    @State private var hovering = false
    @State private var copied = false
    @State private var dwell: Task<Void, Never>?

    private var badge: CIBadge? { CIPresentation.markedBadge(CIPresentation.itemBadge(item, now: now, settings: settings), marker: marker) }
    private var detail: String {
        var parts = ["#\(item.number)"]
        if !item.assignedToMe { parts.append(item.assignedTo ?? "sem responsável") }
        if item.linkedPRCount > 0 { parts.append("\(item.linkedPRCount) PR\(item.linkedPRCount > 1 ? "s" : "")") }
        else if item.state.caseInsensitiveCompare(settings.reviewState) == .orderedSame { parts.append("sem PR") }
        parts.append(CIPresentation.age(item.stateChangedAt, now: now))
        return parts.joined(separator: " · ")
    }
    private var fill: Color { marker == nil ? Color.white.opacity(hovering ? 0.1 : 0.06) : Color.info.opacity(hovering ? 0.22 : 0.15) }

    var body: some View {
        Button { if let url = item.url { NSWorkspace.shared.open(url) } } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.system(size: Typo.body)).foregroundStyle(Color.ink1).lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(detail).font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(Color.ink3).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let badge { Text(badge.text).font(.system(size: Typo.caption, weight: .semibold)).foregroundStyle(badge.tone == .neutral ? Color.ink2 : badge.tone.color).fixedSize() }
                }
            }
            .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 3).padding(.vertical, 6).padding(.leading, 3) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if let url = item.url {
                HoverGlyphButton(symbol: copied ? "checkmark" : "doc.on.doc", size: 10, frame: 22, label: "Copiar link") { copy(url) }
                    .opacity(hovering || copied ? 1 : 0).allowsHitTesting(hovering || copied).padding(2)
            }
        }
        .hoverTracking { hovering = $0 }.animation(Hover.ease, value: hovering)
        .onChange(of: hovering) { _, on in
            dwell?.cancel()
            if on, marker != nil { dwell = Task { try? await Task.sleep(for: .milliseconds(1500)); if !Task.isCancelled { seen() } } }
        }
        .onDisappear { dwell?.cancel() }
        .contextMenu {
            if let url = item.url { Button("Copiar o link", systemImage: "doc.on.doc") { copy(url) } }
            if marker != nil { Button("Marcar como visto", systemImage: "checkmark", action: seen) }
        }
        .help(item.type + " · " + item.state)
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .milliseconds(1500)); copied = false }
    }
}

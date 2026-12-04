import SwiftUI

// Notch em tela única (ADR 2026-11-16, revisão): "Agora" (sessões do Claude e terminais comuns), "No seu nome · Azure" e, no pé, a barra "Abrir".
// O modelo é puro (o que aparece e a altura); a tela só desenha o que ele diz.

/// Uma linha do bloco Azure: um PR que pede você (um aviso do seu PR ou um PR esperando o seu voto) ou um item do board no seu nome.
struct AzureLine: Identifiable, Equatable {
    enum Kind: Equatable { case alert(String), item(Int), pr(Int) }
    /// A cor do filete e do tempo: quebrou (vermelho), pede você (laranja), parado ou crítico (amarelo), o resto em cinza.
    enum Level: Equatable { case broken, needsYou, stale, plain, good }          // good: PR aprovado, tudo certo (verde)
    let id: String
    let kind: Kind
    let number: String?          // "#1040" (só itens)
    let title: String
    let state: String            // "Aprovado", "Em desenvolvimento"…; vazio nos avisos
    let age: String              // "32 d", "12 min"
    let level: Level
    let url: URL?
    var why = ""                 // PR: o que ele pede ("CI falhou", "mudança pedida", "conflito", "revisar"), na cor do filete
    var tint: Color? = nil       // item do board: o filete na cor do tipo, como no Azure (Bug vermelho, User Story azul…)
    var mark: AzureMark? = nil   // há um aviso ainda não visto para esta linha: fundo na cor da gravidade, ponto e "visto" (desenho A de 2026-11-17)
    var card: AzureCard? = nil   // item do board: a ficha que aparece ao lado com o mouse em cima
    var focused = false          // a asa mostrava o aviso desta linha quando a pílula abriu: ela sobe e acende (desenho B de 2026-11-25)
}

/// O aviso ainda não visto de uma linha do painel Azure: o que o gerou e o que dispensar quando você marcar como visto.
struct AzureMark: Equatable {
    enum Tone: Equatable { case red, orange, blue }          // CI falhou · mudança pedida e conflito · item novo e em revisão
    let tone: Tone
    let alertIDs: [String]
    let itemNumber: Int?          // aviso de item: "visto" dispensa os dois (novo e em revisão), como abrir o item
    let label: String             // item: "novo" ou "em revisão" (no PR, o motivo já é o estado do PR)

    static func make(_ alerts: [CIAlert]) -> AzureMark? {
        guard let first = alerts.min(by: { rank($0.kind) < rank($1.kind) }) else { return nil }
        let tone: Tone = first.kind == .checkFailed || first.kind == .buildFailed ? .red : (first.kind == .newItem || first.kind == .itemInReview ? .blue : .orange)
        let number = [CIAlert.Kind.newItem, .itemInReview].contains(first.kind) ? Int(first.id.split(separator: ".")[2]) : nil
        return AzureMark(tone: tone, alertIDs: alerts.map(\.id), itemNumber: number, label: first.kind == .itemInReview ? "em revisão" : (first.kind == .newItem ? "novo" : ""))
    }
    private static func rank(_ k: CIAlert.Kind) -> Int { switch k { case .checkFailed, .buildFailed: return 0; case .changesRequested, .conflict: return 1; case .itemInReview: return 2; default: return 3 } }
}

/// A ficha de um item do board (desenho B de 2026-11-17): o título inteiro, o tipo, a etapa, quem e há quanto tempo, a descrição e os PRs ligados.
struct AzureCard: Equatable {
    struct PR: Equatable { let label: String; let status: String; let warn: Bool }
    let title: String
    let type: String
    let state: String
    let assignedTo: String?
    let inStage: String          // "há 4 d nesta etapa"
    let description: String
    let prs: [PR]

    /// O estado de um PR numa frase curta: aprovações, o que pede ação (mudança, conflito, CI) e as conversas abertas.
    static func status(_ pr: PullRequestSummary) -> (String, Bool) {
        var parts: [String] = [], warn = false
        if pr.isDraft { parts.append("rascunho") }
        if pr.votes.rejected > 0 || pr.votes.waitingForAuthor > 0 { parts.append("mudança pedida"); warn = true }
        if pr.hasMergeConflicts { parts.append("conflito"); warn = true }
        if let c = pr.blockingCheck { parts.append(c.status == .rejected || c.status == .broken ? "CI falhou" : "CI expirou"); warn = true }
        else if !pr.checks.isEmpty { parts.append("CI ok") }
        if pr.votes.total > 0 { parts.append("\(pr.votes.approved) de \(pr.votes.total) aprovações") } else { parts.append("sem revisor") }
        if pr.openComments > 0 { parts.append(pr.openComments == 1 ? "1 conversa" : "\(pr.openComments) conversas") }
        return (parts.joined(separator: " · "), warn)
    }
}

/// A cor de um tipo de item: a que o Azure informa para o projeto; sem ela, a padrão do Azure para os tipos conhecidos.
enum AzureTypeColor {
    static let defaults: [String: String] = ["bug": "CC293D", "user story": "009CCC", "product backlog item": "009CCC", "task": "F2CB1D",
                                             "feature": "773B93", "epic": "FF7B00", "issue": "B4009E", "test case": "004B50"]
    static func hex(project: String, type: String, colors: [String: String]) -> String? {
        colors[BoardSnapshot.flowKey(project: project, type: type)] ?? defaults[type.lowercased()]
    }
    static func color(hex: String) -> Color? {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).suffix(6)
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// O painel "No seu nome · Azure" (desenho A de 2026-11-16): os PRs que pedem você em cima (só quando há) e o board no seu nome embaixo.
/// Pipeline não entra: fica na tela Repos.
struct AzureSummary: Equatable {
    static let prShown = 3
    static let boardShown = 3
    var prs: [AzureLine] = []
    var board: [AzureLine] = []
    var stages = ""              // as duas etapas com mais itens: "Em desenvolvimento 7 · Code Review 6"
    var groups: [AzureGroup] = []   // desenho A de 2026-11-25: um bloco por item do board, com os PRs dele como chips
    var loose: [AzureLine] = []     // os PRs seus abertos que não estão em nenhum item à vista ("PRs sem card")
    var notice: AzureNotice? = nil  // falha do Azure inteiro (sessão, rede, servidor): a faixa no topo
    var isEmpty: Bool { groups.isEmpty && loose.isEmpty }

    /// Quanto tempo sem mudança um item ainda conta como "em andamento" no painel.
    static let recentWindow: TimeInterval = 7 * 86_400
    static let doneNames: Set<String> = ["resolvido", "resolved", "concluído", "concluido", "done", "closed", "fechado", "removido", "removed", "invalidado"]

    /// Os itens do board que o painel mostra: em andamento (nem resolvido, nem concluído, nem removido, pela categoria que o Azure dá à etapa;
    /// sem ela, pelo nome) e com alguma mudança nos últimos 7 dias. Os parados há mais tempo continuam na tela Repos.
    static func inProgress(_ items: [WorkItemSummary], flows: [String: [WorkflowState]], now: Date) -> [WorkItemSummary] {
        items.filter { i in
            let category = flows[BoardSnapshot.flowKey(project: i.project, type: i.type)]?.first { $0.name.caseInsensitiveCompare(i.state) == .orderedSame }?.category
            let finished = [.resolved, .completed, .removed].contains(category ?? .unknown)
                || ((category == nil || category == .unknown) && doneNames.contains(i.state.lowercased()))
            return !finished && now.timeIntervalSince(i.updatedAt ?? i.stateChangedAt) <= recentWindow
        }
    }
    var groupsVisible: [AzureGroup] { Array(groups.prefix(Self.boardShown)) }
    var looseVisible: [AzureLine] { Array(loose.prefix(Self.prShown)) }
    /// A altura da lista que rola: 3 linhas e o espaço entre elas.
    static let boardScrollHeight = UnifiedMetrics.azureRow * CGFloat(boardShown) + UnifiedMetrics.rowGap * CGFloat(boardShown - 1)
    /// A altura dos blocos à vista (os 3 primeiros; passou disso, a lista rola e a altura não muda).
    var groupsScrollHeight: CGFloat { UnifiedMetrics.stack(groupsVisible.map(\.height), gap: UnifiedMetrics.rowGap) }

    /// As alturas das linhas, na ordem da tela: a faixa de falha (se há), os blocos e, se há PR sem card, o rótulo e as linhas dele.
    var rows: [CGFloat] {
        var h: [CGFloat] = notice == nil ? [] : [UnifiedMetrics.azureRow]
        if isEmpty { return h + [UnifiedMetrics.emptyRow] }
        h += groupsVisible.map(\.height)
        if !loose.isEmpty { h += [UnifiedMetrics.subLabel] + looseVisible.map { _ in UnifiedMetrics.azureRow } }
        return h
    }
}

/// Os tamanhos da tela única (uma fonte só para a tela e para a conta da altura).
enum UnifiedMetrics {
    static let blockGap: CGFloat = 12          // entre os painéis
    static let panelPad: CGFloat = 6
    static let panelTitle: CGFloat = 24
    static let rowGap: CGFloat = 2             // entre as linhas de um painel
    static let azureRow: CGFloat = 26
    static let moreRow: CGFloat = 20
    static let emptyRow: CGFloat = 24
    static let subLabel: CGFloat = 20          // "PRs · 2", "Board · 15" dentro do painel Azure
    static let meetingStrip: CGFloat = 30      // a faixa roxa do próximo compromisso
    static let allDayRow: CGFloat = 22         // a linha dos compromissos de dia inteiro
    static let monthNavRow: CGFloat = 22        // "‹ novembro 2026 ›"
    static let monthHeadRow: CGFloat = 14       // SEG TER QUA…
    static let monthCellRow: CGFloat = 28       // uma semana da grade do mês
    static let weekRow: CGFloat = 42           // a fileira dos 7 dias do calendário aberto
    static let searchPad: CGFloat = 4
    static let searchRow: CGFloat = 30
    static let listLabel: CGFloat = 18
    static let resultRow: CGFloat = 30
    static let footer: CGFloat = 16
    static let recentsToggle: CGFloat = 28     // "› Conversas recentes · N" no fim do painel Agora
    static let recentsShown = 4                // aberta, a lista mostra 4 linhas e rola o resto
    static let panelFill = Color.white.opacity(0.045)

    /// A altura de uma pilha: as alturas e o espaço entre elas.
    static func stack(_ h: [CGFloat], gap: CGFloat) -> CGFloat { h.reduce(0, +) + CGFloat(max(h.count - 1, 0)) * gap }
}

struct UnifiedNotchModel: Equatable {
    static let nowShown = 3
    static let azureShown = 3
    static let resultsShown = 4
    static let recentsShown = 4

    var sessions: [AgentSession]
    var terminals: [TerminalSession.ID]
    var showAll: Bool
    var azureOn: Bool
    var azure: AzureSummary
    var music: Bool
    var query: String
    var recents: [Project]
    var results: [Project]
    var pinned: [Project] = []
    var focused = false
    var usage = false
    var calendar = CalendarNotch()
    var history: [ConversationSummary] = []          // conversas encerradas (as vivas ficam em "Agora")
    var historyOpen = false

    var nowCount: Int { sessions.count + terminals.count }
    var nowVisible: Int { min(nowCount, Self.nowShown) }          // passou de 3, a lista rola com 3 à vista (o "+N rodando" saiu)
    var shownSessions: [AgentSession] { Array(sessions.prefix(nowVisible)) }
    var shownTerminals: [TerminalSession.ID] { Array(terminals.prefix(max(0, nowVisible - sessions.count))) }
    var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var hasFooter: Bool { music || usage || calendar.showsFooter }

    // As alturas seguem exatamente a tela: cada painel tem respiro, título e linhas com 2 pt entre elas.
    var nowRows: [CGFloat] {
        var h: [CGFloat] = nowCount == 0 ? [UnifiedMetrics.emptyRow] : []
        h += shownSessions.map { NotchLayout.rowHeight($0) }
        h += Array(repeating: 44, count: shownTerminals.count)
        return h
    }
    /// A linha "Conversas recentes" (some sem conversas antigas) e, aberta, a lista com até 4 linhas à vista.
    var recentsRows: [CGFloat] {
        guard !history.isEmpty else { return [] }
        guard historyOpen else { return [UnifiedMetrics.recentsToggle] }
        let n = min(history.count, UnifiedMetrics.recentsShown)
        return [UnifiedMetrics.recentsToggle, UnifiedMetrics.stack(Array(repeating: NotchLayout.historyRow, count: n), gap: NotchLayout.historyGap)]
    }
    /// A altura da lista do Agora quando ela rola: as 3 primeiras linhas e o espaço entre elas.
    var nowScrollHeight: CGFloat { UnifiedMetrics.stack(nowRows, gap: UnifiedMetrics.rowGap) }
    var azureRows: [CGFloat] { azure.rows }
    var openRows: [CGFloat] {
        var h: [CGFloat] = [UnifiedMetrics.searchRow]
        if searching { h += results.isEmpty ? [UnifiedMetrics.emptyRow] : Array(repeating: UnifiedMetrics.resultRow, count: results.count) }
        else if focused { h += recents.isEmpty ? [UnifiedMetrics.emptyRow] : [UnifiedMetrics.listLabel] + Array(repeating: UnifiedMetrics.resultRow, count: recents.count) }
        return h
    }
    static func panel(_ rows: [CGFloat]) -> CGFloat { UnifiedMetrics.panelPad * 2 + UnifiedMetrics.panelTitle + UnifiedMetrics.stack(rows, gap: UnifiedMetrics.rowGap) }

    /// A altura do conteúdo (sem o cabeçalho): os painéis e o rodapé, com 12 pt entre eles.
    var height: CGFloat {
        if calendar.showsWeek { return Self.panel(calendar.weekRows) }          // o calendário aberto ocupa o notch sozinho
        var blocks: [CGFloat] = []
        if calendar.showsStrip { blocks.append(UnifiedMetrics.meetingStrip) }          // o próximo compromisso, a 1 h ou menos
        blocks.append(Self.panel(nowRows + recentsRows))
        if azureOn { blocks.append(Self.panel(azureRows)) }
        blocks.append(UnifiedMetrics.searchPad * 2 + UnifiedMetrics.stack(openRows, gap: UnifiedMetrics.rowGap))
        if hasFooter { blocks.append(UnifiedMetrics.footer) }
        return UnifiedMetrics.stack(blocks, gap: UnifiedMetrics.blockGap)
    }

    /// O estado de um PR seu numa palavra, com a cor e a ordem: o que quebrou primeiro, depois o que pede você, o que espera revisão, o rascunho
    /// e, por último, o aprovado (verde, tudo certo).
    static func prStatus(_ pr: PullRequestSummary) -> (why: String, level: AzureLine.Level, rank: Int) {
        if let c = pr.blockingCheck { return (c.status == .rejected || c.status == .broken ? "CI falhou" : "CI expirou", .broken, 0) }
        if pr.votes.rejected > 0 || pr.votes.waitingForAuthor > 0 { return ("mudança pedida", .needsYou, 1) }
        if pr.hasMergeConflicts { return ("conflito", .needsYou, 1) }
        if pr.isDraft { return ("rascunho", .plain, 3) }
        if pr.votes.approved > 0 { return ("aprovado", .good, 4) }
        return ("aguardando revisão", .plain, 2)
    }

    /// O painel Azure (2026-11-17). PRs: só os que você abriu e que tiveram atividade nos últimos 7 dias, cada um com o estado (erro, mudança pedida, conflito, aguardando revisão, aprovado);
    /// para revisar, você se guia pelo board. Board: os itens no seu nome em andamento, os parados primeiro, depois o que mudou de etapa por último.
    /// Pipeline, item novo e item em revisão não viram linha.
    static func azure(alerts: [CIAlert] = [], myPRs: [PullRequestSummary], items all: [WorkItemSummary], flows: [String: [WorkflowState]] = [:],
                      typeColors: [String: String] = [:], now: Date, settings: BoardSettings, notice: AzureNotice? = nil, focus: Set<String> = []) -> AzureSummary {
        let items = AzureSummary.inProgress(all, flows: flows, now: now)
        // Os avisos ainda não vistos, ligados à linha deles: o id do aviso carrega o do PR ("ci.pr.<id>.check") ou o número do item ("ci.item.1040.review").
        var byPR: [String: [CIAlert]] = [:], byItem: [Int: [CIAlert]] = [:]
        for a in alerts {
            let parts = a.id.split(separator: ".")
            if a.id.hasPrefix("ci.pr."), [.checkFailed, .changesRequested, .conflict].contains(a.kind) { byPR[parts.dropFirst(2).dropLast().joined(separator: "."), default: []].append(a) }
            else if a.id.hasPrefix("ci.item."), parts.count == 4, let n = Int(parts[2]) { byItem[n, default: []].append(a) }
        }
        func short(_ age: String) -> String { age.hasPrefix("há ") ? String(age.dropFirst(3)) : age }
        func isFocus(_ pr: PullRequestSummary) -> Bool { (byPR[pr.id] ?? []).contains { focus.contains($0.id) } }
        // Só os abertos com alguma atividade (push, voto, comentário) nos últimos 7 dias, como o board.
        let open = myPRs.filter { $0.isOpen && now.timeIntervalSince($0.activityAt) <= AzureSummary.recentWindow }.sorted { a, b in
            let fa = isFocus(a), fb = isFocus(b)          // o que a asa mostrava primeiro
            if fa != fb { return fa }
            let ma = byPR[a.id] != nil, mb = byPR[b.id] != nil          // com aviso novo primeiro
            if ma != mb { return ma }
            let ra = prStatus(a).rank, rb = prStatus(b).rank
            return ra != rb ? ra < rb : a.activityAt > b.activityAt
        }
        let prs: [AzureLine] = open.map { pr in
            let s = prStatus(pr)
            let age: String = short(CIPresentation.age(pr.activityAt, now: now))          // há quanto tempo algo aconteceu no PR
            return AzureLine(id: "pr.\(pr.id)", kind: .pr(pr.number), number: "PR #\(pr.number)", title: pr.title, state: "", age: age, level: s.level, url: pr.url, why: s.why,
                             mark: byPR[pr.id].flatMap(AzureMark.make), focused: isFocus(pr))
        }
        let board = items.map { i -> (AzureLine, Int) in
            let stale = CIPresentation.staleLevel(i, now: now, settings: settings) != .none
            let card = AzureCard(title: i.title, type: i.type, state: i.state, assignedTo: i.assignedTo, inStage: CIPresentation.age(i.stateChangedAt, now: now) + " nesta etapa",
                                 description: i.summary, prs: i.linkedPRs.map { pr in let s = AzureCard.status(pr); return AzureCard.PR(label: "PR #\(pr.number)", status: s.0, warn: s.1) })
            let tint = AzureTypeColor.hex(project: i.project, type: i.type, colors: typeColors).flatMap(AzureTypeColor.color(hex:))
            let line = AzureLine(id: "item.\(i.number)", kind: .item(i.number), number: "#\(i.number)", title: i.title, state: i.state,
                                 age: short(CIPresentation.age(i.stateChangedAt, now: now)), level: stale ? .stale : .plain, url: i.url, tint: tint, mark: byItem[i.number].flatMap(AzureMark.make), card: card)
            return (line, stale ? i.daysInState(now: now) : -1)
        }
        let order = board.enumerated().sorted { a, b in
            let ma = a.element.0.mark != nil, mb = b.element.0.mark != nil          // com aviso novo primeiro; depois os parados; depois o que mudou por último
            if ma != mb { return ma }
            return a.element.1 != b.element.1 ? a.element.1 > b.element.1 : (items[a.offset].stateChangedAt > items[b.offset].stateChangedAt)
        }
        let counts = Dictionary(grouping: items, by: \.state).map { ($0.key, $0.value.count) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        // Desenho A de 2026-11-25: o PR vira chip do item dele. Os checks e os votos vêm dos seus PRs (uma consulta por PR); o item só traz o resumo.
        var mine: [String: PullRequestSummary] = [:]
        for pr in myPRs { mine[pr.id] = pr }
        var linked = Set<String>()
        let groups = order.map { entry -> AzureGroup in
            let item = items[entry.offset]
            let prs = item.linkedPRs.filter(\.isOpen).map { mine[$0.id] ?? $0 }
            prs.forEach { linked.insert($0.id) }
            let marks = (byItem[item.number] ?? []) + prs.flatMap { byPR[$0.id] ?? [] }
            return AzureGroup.make(base: entry.element.0, prs: prs, marks: marks, focus: focus)
        }
        // Com aviso novo primeiro; depois quem tem problema (build e conflito, mudança pedida, conversas); depois os parados e o que mudou por último (a ordem do board).
        let sorted = groups.enumerated().sorted { a, b in
            if a.element.focused != b.element.focused { return a.element.focused }          // o que a asa mostrava, primeiro
            let ma = a.element.line.mark != nil, mb = b.element.line.mark != nil
            if ma != mb { return ma }
            return a.element.severity != b.element.severity ? a.element.severity < b.element.severity : a.offset < b.offset
        }.map(\.element)
        let loose = zip(open, prs).filter { !linked.contains($0.0.id) }.map(\.1)          // `prs` segue a ordem de `open`
        return AzureSummary(prs: prs, board: order.map { $0.element.0 }, stages: counts.prefix(2).map { "\($0.0) \($0.1)" }.joined(separator: " · "),
                            groups: sorted, loose: loose, notice: notice)
    }
}

@MainActor
extension UnifiedNotchModel {
    static func make(sessions: [AgentSession], shell: ShellState, showAll: Bool, music: Bool, azureOn: Bool, usage: Bool = false, now: Date = Date()) -> UnifiedNotchModel {
        let all = LaunchTargets.flatten(shell.projects?.projects ?? [])
        let used = shell.projectUsage.lastUsed
        let snap = shell.ci?.snapshot
        let azure = azureOn ? azure(alerts: shell.ciAlerts?.notchAlerts ?? [], myPRs: snap?.myPullRequests ?? [],
                                    items: snap?.board?.myItems ?? [], flows: snap?.board?.flows ?? [:], typeColors: snap?.board?.typeColors ?? [:], now: now, settings: BoardSettings(Preferences.shared.settings),
                                    notice: AzureNotice.make(shell.ci?.state, now: now), focus: shell.wingFocus) : AzureSummary()
        return UnifiedNotchModel(sessions: sessions, terminals: shell.plainTerminals.filter { $0.exitCode == nil }.map(\.id), showAll: showAll, azureOn: azureOn, azure: azure,
                                 music: music, query: shell.launcherQuery,
                                 recents: LaunchTargets.recents(all, lastUsed: used, activity: GitActivity.lastTouched(all.map(\.path)), limit: recentsShown),
                                 results: LaunchTargets.matches(all, query: shell.launcherQuery, lastUsed: used, pinned: shell.launcherPins.paths, limit: resultsShown),
                                 pinned: LaunchTargets.pinned(all, paths: shell.launcherPins.paths), focused: shell.launcherFocused, usage: usage,
                                 calendar: CalendarNotch.make(shell.calendar, open: shell.calendarOpen, day: shell.calendarDay, now: now, month: shell.calendarMonth ? (shell.calendarMonthAnchor, shell.calendarPicked) : nil),
                                 history: Array(shell.recentConversations(live: sessions).prefix(120)), historyOpen: shell.historyExpanded)
    }
}

extension AzureMark.Tone {
    var color: Color { switch self { case .red: return .bad; case .orange: return .claude; case .blue: return .info } }
}

extension AzureLine.Level {
    var color: Color {
        switch self { case .broken: return .bad; case .needsYou: return .claude; case .stale: return .warn; case .plain: return .ink3; case .good: return .ok }
    }
}

/// Um painel da tela única: o fundo suave, o título (e uma ação à direita) e as linhas, sem cartão por linha.
struct NotchPanelBox<Content: View>: View {
    let title: String
    var trailing: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink2)
                Spacer(minLength: 6)
                if let trailing, let action { HoverLink(text: trailing, action: action) }
            }
            .padding(.horizontal, 6).frame(height: UnifiedMetrics.panelTitle)
            VStack(spacing: UnifiedMetrics.rowGap) { content() }
        }
        .padding(UnifiedMetrics.panelPad)
        .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
    }
}

/// A tela única do notch novo: os painéis Agora, Azure e Abrir, e o rodapé com a música e o uso.
struct UnifiedNotchView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var shell: ShellState
    @ObservedObject var music: MusicStore
    let model: UnifiedNotchModel

    var body: some View {
        Group {
            if model.calendar.showsWeek {
                CalendarWeekPanel(calendar: model.calendar, select: { d in withAnimation(Hover.ease) { shell.calendarDay = d } },
                                  pick: { d in withAnimation(Hover.ease) { shell.calendarPicked = d } },
                                  toggleMonth: { withAnimation(Anim.morph) { if model.calendar.month == nil { shell.showCalendarMonth() } else { shell.showCalendarWeek() } } },
                                  moveMonth: { n in withAnimation(Hover.ease) { shell.moveCalendarMonth(by: n) } },
                                  close: { withAnimation(Anim.morph) { shell.calendarOpen = false } })
            } else { screen }
        }
        .onDisappear { shell.calendarOpen = false }          // a pílula fechou: na próxima vez ela volta à tela de sempre
    }

    private var screen: some View {
        VStack(spacing: UnifiedMetrics.blockGap) {
            if model.calendar.showsStrip {
                MeetingStrip(calendar: model.calendar, dismiss: { e in withAnimation(Anim.morph) { shell.calendar?.dismiss(e) } }) { withAnimation(Anim.morph) { shell.toggleCalendar() } }
            }
            NotchPanelBox(title: "Agora") {
                if model.nowCount == 0 { emptyLine("Nada rodando agora") }
                if model.nowCount > UnifiedNotchModel.nowShown {
                    ScrollingRows(height: model.nowScrollHeight) { nowList }          // mais de 3: rola aqui dentro, com 3 à vista
                } else {
                    nowList
                }
                if !model.history.isEmpty { recents }
            }
            if model.azureOn {
                NotchPanelBox(title: "No seu nome · Azure", trailing: "ver todos ↗", action: { shell.openRepos() }) {
                    AzureSummaryLines(summary: model.azure, shell: shell, wide: true, loading: shell.ci?.snapshot?.board == nil)
                }
                .onAppear { shell.ci?.setTabVisible(true) }          // abriu o notch: relê o Azure na hora (no máximo a cada 15 s) e segue no ritmo rápido
                .onDisappear { shell.ci?.setTabVisible(false) }
            }
            LauncherBar(shell: shell, store: store, model: model)
                .padding(UnifiedMetrics.searchPad)
                .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
            if model.hasFooter { footer }
        }
    }

    /// "› Conversas recentes · N": recolhida até o clique; aberta, as conversas encerradas (clicar retoma). Fechar a pílula recolhe de novo.
    @ViewBuilder private var recents: some View {
        RecentsToggle(count: model.history.count, open: model.historyOpen) {
            withAnimation(Anim.morph) { shell.historyExpanded.toggle() }
            if shell.historyExpanded { shell.history?.refresh() }
        }
        .onAppear { shell.history?.refresh() }
        .onDisappear { shell.historyExpanded = false }
        if model.historyOpen {
            GeometryReader { g in
                ScrollView {
                    LazyVStack(spacing: NotchLayout.historyGap) { ForEach(model.history) { HistoryRow(conversation: $0, store: store, shell: shell) } }
                }
                .scrollIndicators(.hidden)
                .environment(\.hoverClip, g.frame(in: .named(HoverField.space)))
            }
            .frame(height: model.recentsRows.last ?? 0)
        }
    }

    /// As sessões e os terminais do Agora (todos: quem limita o que se vê é a rolagem).
    @ViewBuilder private var nowList: some View {
        ForEach(model.sessions) { SessionRow(session: $0, store: store, flat: true) }
        ForEach(model.terminals, id: \.self) { id in
            if let t = shell.terminalList.first(where: { $0.id == id }) {
                TerminalCardRow(shell: shell, terminal: t, selected: false) { withAnimation(Anim.morph) { shell.showTerminal(t) } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card))
            }
        }
    }

    /// O rodapé: a música (capa pequena, ▶ ⏭) à esquerda e o uso do Claude à direita, em cinza.
    private var footer: some View {
        HStack(spacing: 8) {
            if model.music, let now = music.nowPlaying { FooterMusic(music: music, now: now) }
            Spacer(minLength: 6)
            if model.calendar.showsFooter { CalendarFootnote(calendar: model.calendar) { withAnimation(Anim.morph) { shell.toggleCalendar(day: model.calendar.footerDay) } } }
            if model.usage { UsageFootnoteView(store: store).fixedSize().layoutPriority(2) }          // o uso nunca é cortado: quem cede é o calendário e depois a música
        }
        .padding(.horizontal, 6).frame(height: UnifiedMetrics.footer)
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.emptyRow)
    }

    private func moreLine(_ text: String, action: @escaping () -> Void) -> some View {
        MoreLine(text: text, action: action)
    }
}

/// O "+N …" de um painel: linha clicável (fundo e texto acendem).
struct MoreLine: View {
    let text: String
    let action: () -> Void
    @State private var on = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: Typo.meta)).foregroundStyle(on ? Color.ink1 : Color.ink3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.moreRow).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill { on = $0 }
    }
}

/// Uma linha densa do Azure: o filete da cor do estado, o número em cinza e o título; à direita o que o PR pede (na cor do filete) ou a etapa
/// do item (em cinza, só onde cabe) e o tempo (amarelo no item parado). O clique abre no Azure (sem link, no app); com o mouse, "copiar o link".
struct AzureLineRow: View {
    let line: AzureLine
    var showsState = true
    let fallback: () -> Void
    var onHover: (Bool) -> Void = { _ in }
    var onSeen: (AzureMark) -> Void = { _ in }          // "visto": dispensa o aviso desta linha
    @State private var hovering = false
    @State private var copied = false
    @State private var dwell: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 6) {
            Button { if let url = line.url { NSWorkspace.shared.open(url) } else { fallback() } } label: {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 1.5).fill(line.tint ?? line.level.color).frame(width: 3, height: 15)
                    if let m = line.mark { Circle().fill(m.tone.color).frame(width: 6, height: 6).padding(.leading, -3) }          // o ponto do aviso novo
                    (Text(verbatim: line.number.map { $0 + " " } ?? "").foregroundStyle(line.mark == nil ? Color.ink2 : Color.ink1).fontWeight(line.mark == nil ? .regular : .semibold)
                     + Text(verbatim: line.title).foregroundStyle(Color.ink1).fontWeight(line.number == nil ? .semibold : .regular))
                        .font(.system(size: Typo.body)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 6)
                    if !line.why.isEmpty { Text(line.why).font(.system(size: Typo.meta)).foregroundStyle(line.level.color).fixedSize() }
                    else if let m = line.mark, !m.label.isEmpty { Text(m.label).font(.system(size: Typo.meta)).foregroundStyle(m.tone.color).fixedSize() }          // item: "novo" ou "em revisão"
                    else if showsState, !line.state.isEmpty {          // a etapa à direita: o título cortado não a esconde mais
                        Text(line.state).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1).truncationMode(.tail).frame(maxWidth: 130, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help((line.state.isEmpty ? "" : line.state + " · ") + (line.url == nil ? "Ver no app" : "Abrir no Azure"))
            if hovering, let url = line.url {
                if copied {
                    Text("copiado").font(.system(size: Typo.caption)).foregroundStyle(Color.ok).fixedSize().transition(.opacity)
                } else {
                    HoverGlyphButton(symbol: "link", size: 10, frame: 20, label: "Copiar o link") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        withAnimation(Hover.ease) { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(Hover.ease) { copied = false } }
                    }
                    .help("Copiar o link")
                    .transition(.opacity)
                }
            }
            if hovering, let m = line.mark {          // "visto": só um ✓ discreto (o ícone é o mesmo em toda a tela)
                HoverGlyphButton(symbol: "checkmark", size: 10, frame: 20, label: "Marcar como visto") { onSeen(m) }.help("Marcar como visto").transition(.opacity)
            }
            Text(line.age).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(line.level == .stale ? line.level.color : Color.ink3).fixedSize()
        }
        .padding(.horizontal, 6).frame(height: UnifiedMetrics.azureRow)
        .background(markFill, in: RoundedRectangle(cornerRadius: Radius.control))
        // Só a animação do hover (2026-11-17): a ficha ao lado foi desligada. O balão abria sob o cursor, a linha perdia o mouse
        // e o botão de copiar o link sumia antes do clique (era preciso clicar 2 ou 3 vezes). `AzureCardView` fica para quando houver outro lugar para ela.
        .hoverFill { inside in
            hovering = inside; onHover(inside)
            dwell?.cancel()
            // 1,5 s com o mouse em cima de uma linha com aviso: você viu, a marca some (como na tela Repos e nas conclusões do Agora).
            if inside, let m = line.mark { dwell = Task { try? await Task.sleep(for: .milliseconds(1500)); if !Task.isCancelled { onSeen(m) } } }
        }
        .animation(Hover.ease, value: hovering)
        .onDisappear { dwell?.cancel() }
    }

    /// O fundo da linha com aviso novo: a cor da gravidade (vermelho quebrou, laranja pede você, azul notícia), um pouco mais forte com o mouse.
    private var markFill: Color { line.mark.map { $0.tone.color.opacity(hovering ? 0.2 : 0.13) } ?? .clear }
}

/// A ficha do item, ao lado da linha: só leitura (o clique na linha abre o Azure). Tipo e etapa em cima, o título inteiro, quem e há quanto tempo,
/// a descrição (texto simples, cortada) e os PRs ligados com o estado de cada um.
struct AzureCardView: View {
    let card: AzureCard
    let number: String
    let tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5).fill(tint ?? Color.ink3).frame(width: 3, height: 12)
                Text(verbatim: "\(card.type) \(number)").foregroundStyle(Color.ink2)
                Text("·").foregroundStyle(Color.ink3)
                Text(card.state).foregroundStyle(Color.ink2)
            }
            .font(.system(size: Typo.meta)).lineLimit(1)
            Text(card.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1).fixedSize(horizontal: false, vertical: true)
            Text([card.assignedTo, card.inStage].compactMap { $0 }.joined(separator: " · ")).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3)
            if !card.description.isEmpty {
                Text(card.description).font(.system(size: Typo.body)).foregroundStyle(Color.ink2).lineLimit(8).fixedSize(horizontal: false, vertical: true)
            }
            if card.prs.isEmpty {
                Text("Sem PR ligado").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(card.prs, id: \.label) { pr in
                        (Text(pr.label + "  ").foregroundStyle(Color.ink1).fontWeight(.medium) + Text(pr.status).foregroundStyle(pr.warn ? Color.claude : Color.ink3))
                            .font(.system(size: Typo.meta)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12).frame(width: 300, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }
}

/// A barra "Abrir" em uma linha: o campo e, à direita, os fixos (parado). Com foco, a borda e a dica de teclado; embaixo, os recentes (vazio)
/// ou os resultados (digitando). ⏎ Claude, ⌘⏎ terminal, ↑↓ escolhe, Esc limpa.
struct LauncherBar: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var store: SessionStore
    let model: UnifiedNotchModel
    @FocusState private var focused: Bool
    @State private var cursor = 0
    @State private var fieldHover = false

    private var active: Bool { model.focused || model.searching }

    var body: some View {
        VStack(spacing: UnifiedMetrics.rowGap) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Color.ink3)
                TextField("Abrir em…", text: $shell.launcherQuery)
                    .textFieldStyle(.plain).font(.system(size: Typo.body)).foregroundStyle(.white)
                    .focused($focused)
                    .onSubmit { launch(.claude) }
                    .onKeyPress(.downArrow) { cursor = min(cursor + 1, max((model.searching ? model.results : model.recents).count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { cursor = max(cursor - 1, 0); return .handled }
                    .onKeyPress(keys: [.return]) { press in press.modifiers.contains(.command) ? { launch(.shell); return .handled }() : .ignored }
                    .onExitCommand { if shell.launcherQuery.isEmpty { focused = false } else { shell.launcherQuery = "" } }
                    .frame(minWidth: 70)
                if active {
                    Text("⏎ Claude · ⌘⏎ terminal").font(.system(size: Typo.caption)).foregroundStyle(Color.ink3).fixedSize()
                } else if !model.pinned.isEmpty {
                    ViewThatFits(in: .horizontal) {          // os fixos que cabem; os do fim saem primeiro
                        ForEach((1...model.pinned.count).reversed(), id: \.self) { n in
                            HStack(spacing: 4) { ForEach(model.pinned.prefix(n)) { p in PinnedChip(project: p, pins: shell.launcherPins) { open(p, $0) } } }
                        }
                    }
                    .layoutPriority(1)          // os fixos pegam o espaço primeiro; o campo fica com o resto (no mínimo 70)
                } else {
                    Text("fixe com o alfinete na busca").font(.system(size: Typo.caption)).foregroundStyle(Color.ink3).lineLimit(1)
                }
            }
            .padding(.horizontal, 8).frame(height: UnifiedMetrics.searchRow)
            .background(active ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(active ? Color.white.opacity(0.28) : (fieldHover ? Color.white.opacity(0.14) : .clear), lineWidth: 1))
            .hoverTracking { fieldHover = $0 }          // um contorno fino mostra que é um campo
            .animation(Hover.ease, value: fieldHover)
            .animation(Hover.ease, value: active)
            if model.searching {
                if model.results.isEmpty {
                    emptyLine("Nada com \u{201C}\(shell.launcherQuery)\u{201D}")
                } else {
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { i, p in ResultRow(project: p, highlighted: i == cursor, pins: shell.launcherPins, onHover: { cursor = i }) { open(p, $0) } }
                }
            } else if model.focused {
                if model.recents.isEmpty {
                    emptyLine("Nenhum projeto ainda: adicione no painel de Projetos do app")
                } else {
                    Text("Recentes").font(.system(size: Typo.caption, weight: .semibold)).textCase(.uppercase).tracking(0.8).foregroundStyle(Color.ink3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8).frame(height: UnifiedMetrics.listLabel)
                    ForEach(Array(model.recents.enumerated()), id: \.element.id) { i, p in ResultRow(project: p, highlighted: i == cursor, pins: shell.launcherPins, onHover: { cursor = i }) { open(p, $0) } }
                }
            }
        }
        .onAppear {
            shell.projects?.refresh()          // a lista de projetos (e as pastas dos grupos) só é lida a pedido
            if shell.launcherFocusRequest { shell.launcherFocusRequest = false; DispatchQueue.main.async { focused = true } }          // veio do "＋" das abas do terminal
        }
        .onChange(of: focused) { _, on in store.setFieldFocused(on); shell.launcherFocused = on; if on { shell.projects?.refresh() } }          // digitando, a pílula não recolhe
        .onChange(of: shell.launcherQuery) { _, _ in cursor = 0 }
        .onDisappear { store.setFieldFocused(false); shell.launcherFocused = false }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8).frame(height: UnifiedMetrics.emptyRow)
    }

    private func launch(_ kind: TerminalSession.Kind) {
        let list = model.searching ? model.results : model.recents          // com o campo vazio, ⏎ abre o recente realçado
        guard list.indices.contains(cursor) else { return }
        open(list[cursor], kind)
    }

    private func open(_ p: Project, _ kind: TerminalSession.Kind) {
        shell.launcherQuery = ""
        withAnimation(Anim.morph) { shell.openTerminal(kind, in: p.path, forceNew: true) }          // abre na pílula, como o painel de Projetos
    }
}

/// Um projeto fixado, compacto: a estrela e o nome abrem o Claude; o ícone de terminal ao lado abre um terminal. O botão direito desafixa,
/// muda a ordem ou abre no Finder.
struct PinnedChip: View {
    let project: Project
    @ObservedObject var pins: LauncherPins
    let open: (TerminalSession.Kind) -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button { open(.claude) } label: {
                HStack(spacing: 4) { ClaudeMark(size: 9, color: .claude); Text(project.name).lineLimit(1) }
                    .font(.system(size: Typo.meta)).foregroundStyle(Color.ink1).padding(.leading, 6).padding(.trailing, 5).frame(height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).hoverFill(radius: 0, fill: 0.08).help("Abrir o Claude em \(project.name)")          // cada metade acende sozinha
            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 12)
            Button { open(.shell) } label: {
                Image(systemName: "apple.terminal").font(.system(size: 10)).foregroundStyle(Color.ink2).padding(.horizontal, 5).frame(height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).hoverFill(radius: 0, fill: 0.08).help("Abrir um terminal em \(project.name)")
        }
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.control))
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
        .fixedSize()
        .contextMenu {
            Button("Desafixar") { pins.toggle(project.path) }
            Button("Mover para a esquerda") { pins.move(project.path, by: -1) }
            Button("Mover para a direita") { pins.move(project.path, by: 1) }
            Divider()
            Button("Abrir no Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) }
        }
    }
}

/// Um resultado da busca: o nome (e a pasta-mãe), com ✳ e ›_ à direita. O realçado é o que o ⏎ abre.
struct ResultRow: View {
    let project: Project
    let highlighted: Bool
    @ObservedObject var pins: LauncherPins
    var onHover: () -> Void = {}          // o mouse move o realce do teclado (⏎ abre onde o mouse está)
    let open: (TerminalSession.Kind) -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button { open(.claude) } label: {
                HStack(spacing: 6) {
                    Text(project.name).font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(Color.ink1).lineLimit(1)
                    Text(((project.path as NSString).deletingLastPathComponent as NSString).lastPathComponent).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1)
                    if project.isGroup {
                        Text("grupo").font(.system(size: Typo.caption)).foregroundStyle(Color.ink3)
                            .padding(.horizontal, 4).overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.2), lineWidth: 1)).fixedSize()
                    } else if project.branch == nil {
                        Text("sem git").font(.system(size: Typo.caption)).foregroundStyle(Color.ink3)
                            .padding(.horizontal, 4).overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.2), lineWidth: 1)).fixedSize()
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
            let pinned = pins.isPinned(project.path)
            Button { pins.toggle(project.path) } label: {
                Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 10)).foregroundStyle(pinned ? Color.warn : Color.ink3).rotationEffect(.degrees(45)).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor().disabled(!pinned && pins.isFull)
            .help(pinned ? "Desafixar" : (pins.isFull ? "Máximo de \(LauncherPins.limit) fixos" : "Fixar no pé do notch"))
            Button { open(.shell) } label: { Image(systemName: "apple.terminal").font(.system(size: 11)).foregroundStyle(Color.ink2).frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.plain).pointerCursor().help("Terminal")
            Button { open(.claude) } label: { ClaudeMark(size: 11, color: .claude).frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.plain).pointerCursor().help("Claude")
        }
        .padding(.horizontal, 8).frame(height: UnifiedMetrics.resultRow)
        .background(highlighted ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
        .hoverTracking(pointer: true) { if $0 { onHover() } }
        .animation(Hover.ease, value: highlighted)
    }
}

/// O conteúdo do painel "No seu nome · Azure" (desenho A de 2026-11-25): um bloco por item do board, com os PRs dele como chips, e "PRs sem card" embaixo.
struct AzureSummaryLines: View {
    let summary: AzureSummary
    let shell: ShellState
    var wide = true
    var loading = false

    var body: some View {
        if let notice = summary.notice { AzureNoticeBar(notice: notice) }
        Group {
            if summary.isEmpty {
                Text(loading ? "Lendo o Azure…" : "Nada no seu nome").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.emptyRow)
            }
            if !summary.groups.isEmpty {
                // Mais de 3 blocos: a lista rola aqui dentro, com 3 à vista (a altura do painel não muda).
                if summary.groups.count > AzureSummary.boardShown { ScrollingRows(height: summary.groupsScrollHeight) { groupList } } else { groupList }
            }
            if !summary.loose.isEmpty {
                label("PRs sem card · \(summary.loose.count)", trailing: "")
                if summary.loose.count > AzureSummary.prShown {
                    ScrollingRows(height: AzureSummary.boardScrollHeight) { looseList }
                } else {
                    looseList
                }
            }
        }
        .opacity(summary.notice == nil ? 1 : 0.55)          // com a falha do Azure, o que se vê é o último dado, esmaecido
    }

    @ViewBuilder private var groupList: some View {
        ForEach(summary.groups) { group in AzureGroupRow(group: group, fallback: { open(group.line) }, onSeen: seen) }
    }

    @ViewBuilder private var looseList: some View {
        ForEach(summary.loose) { line in
            AzureLineRow(line: line, showsState: false, fallback: { open(line) }, onSeen: seen).modifier(FocusPulse(active: line.focused, color: line.level.color))
        }
    }

    private func label(_ text: String, trailing: String) -> some View {
        HStack(spacing: 6) {
            Text(text)
            Spacer(minLength: 6)
            if !trailing.isEmpty { Text(trailing).lineLimit(1).truncationMode(.tail) }
        }
        .font(.system(size: Typo.caption)).foregroundStyle(Color.ink3)
        .padding(.horizontal, 6).frame(height: UnifiedMetrics.subLabel)
    }

    /// Marcar como visto: dispensa o aviso da linha (o item, os dois: novo e em revisão). Some a marca, e a asa e o cartão deixam de apontar para ele.
    private func seen(_ m: AzureMark) {
        if let n = m.itemNumber { shell.ciAlerts?.dismissItem(n) } else { m.alertIDs.forEach { shell.ciAlerts?.dismiss($0) } }
    }

    private func open(_ line: AzureLine) {
        switch line.kind {
        case .alert(let id): shell.openRepos(alertID: id)
        case .item: shell.openRepos(area: .board)
        case .pr: shell.openRepos(area: .prs)
        }
    }
}

/// Uma lista que rola dentro de um painel da tela única, numa altura fixa (3 linhas à vista). A linha rolada para fora da vista não acende.
struct ScrollingRows<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { g in
            ScrollView(.vertical) { VStack(spacing: UnifiedMetrics.rowGap) { content() } }
                .scrollIndicators(.automatic)
                .environment(\.hoverClip, g.frame(in: .named(HoverField.space)))
        }
        .frame(height: height)
    }
}

/// O calendário no notch (desenho B de 2026-11-17): a faixa roxa do próximo compromisso a 1 h ou menos, o dia aberto por um clique e o
/// próximo no rodapé quando ainda falta mais. Puro: a tela só desenha.
struct CalendarNotch: Equatable {
    static let monthDayShown = 3          // com o mês aberto, a lista do dia mostra 3 antes de rolar
    static let dayShown = 6          // com o calendário aberto ocupando o notch, cabem 6 compromissos antes de rolar
    var access: CalendarStore.Access = .off
    var moment: CalendarDay.Moment = .none
    var open = false
    var selected = 0
    var week: [CalendarDay.Day] = []
    var now = Date.distantPast
    /// O mês aberto no lugar da semana (nil = a semana).
    var month: Month?

    struct Month: Equatable {
        var anchor: Date
        var picked: Date
        var grid: [[CalendarDay.Cell]]
        var day: CalendarDay.Day
    }

    var showsStrip: Bool { access == .granted && moment.showsStrip }
    /// O calendário aberto (ícone, faixa ou rodapé): a semana e o dia escolhido, sozinhos no notch.
    var showsWeek: Bool { access == .granted && open && !week.isEmpty }
    var day: CalendarDay.Day? { month?.day ?? (week.indices.contains(selected) ? week[selected] : week.first) }
    var shownLimit: Int { month == nil ? Self.dayShown : Self.monthDayShown }
    /// O ponto roxo no ícone do cabeçalho: um compromisso a 1 h ou menos, ou acontecendo.
    var hasSoon: Bool { showsStrip }
    /// O dia que o rodapé abre: o do próximo compromisso (hoje ou amanhã).
    var footerDay: Int { if case .later(_, true) = moment { return 1 }; return 0 }
    /// No rodapé: o próximo quando falta mais de 1 h (hoje ou amanhã), ou "sem acesso" (com o módulo ligado). Com a faixa, sai do rodapé.
    var showsFooter: Bool {
        switch access {
        case .denied: return true
        case .granted: if case .later = moment { return true }; return false
        default: return false
        }
    }
    /// As linhas do calendário aberto: a fileira da semana, os de dia inteiro (se há) e os compromissos do dia (até 6; o resto rola).
    var weekRows: [CGFloat] {
        guard let day else { return [UnifiedMetrics.emptyRow] }
        var h: [CGFloat] = [UnifiedMetrics.weekRow]
        if let month { h = [UnifiedMetrics.monthNavRow, UnifiedMetrics.monthHeadRow] + month.grid.map { _ in UnifiedMetrics.monthCellRow } }
        if !day.allDay.isEmpty { h.append(UnifiedMetrics.allDayRow) }
        if day.timed.isEmpty { if day.allDay.isEmpty { h.append(UnifiedMetrics.emptyRow) } }
        else { h += day.timed.prefix(shownLimit).map { _ in UnifiedMetrics.azureRow } }
        return h
    }
    static func listScrollHeight(_ shown: Int) -> CGFloat { UnifiedMetrics.azureRow * CGFloat(shown) + UnifiedMetrics.rowGap * CGFloat(shown - 1) }

    @MainActor static func make(_ store: CalendarStore?, open: Bool, day: Int, now: Date, month: (anchor: Date, picked: Date)? = nil) -> CalendarNotch {
        guard let store, store.access != .off else { return CalendarNotch() }
        let shown = month.map { m in Month(anchor: m.anchor, picked: m.picked, grid: CalendarDay.monthGrid(store.monthEvents, anchor: m.anchor),
                                           day: CalendarDay.day(store.monthEvents, on: m.picked)) }
        return CalendarNotch(access: store.access, moment: CalendarDay.moment(store.upcoming, now: now), open: open, selected: day,
                             week: CalendarDay.week(store.events, now: now), now: now, month: shown)
    }
}

/// O botão "Entrar" da reunião: abre o link (Meet, Teams, Zoom). Cheio quando é a hora; contornado antes.
struct JoinButton: View {
    let url: URL
    var filled = true
    @State private var hovering = false
    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Text("Entrar").font(.system(size: Typo.meta, weight: .semibold))
                .foregroundStyle(filled ? Color.black.opacity(0.85) : Color.calendar)
                .padding(.horizontal, 8).frame(height: 20)
                .background(filled ? Color.calendar.opacity(hovering ? 1 : 0.88) : Color.calendar.opacity(hovering ? 0.18 : 0), in: RoundedRectangle(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Color.calendar.opacity(filled ? 0 : 0.5), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverFill(radius: Radius.control, fill: 0) { hovering = $0 }
        .help(url.host ?? "Entrar na reunião")
    }
}

/// A faixa roxa no topo do notch aberto: o próximo compromisso (a 1 h ou menos) ou o que está acontecendo, com "Entrar" quando há link.
/// Clicar na faixa abre ou fecha o dia logo embaixo.
struct MeetingStrip: View {
    let calendar: CalendarNotch
    let dismiss: (CalendarEvent) -> Void          // "visto": o compromisso sai da faixa, da asa e do rodapé (continua na lista do dia)
    let onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        if let e = calendar.moment.event {
            HStack(spacing: 9) {
                Button(action: onToggle) {
                    HStack(spacing: 9) {
                        Image(systemName: "calendar").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.calendar)
                        (Text(CalendarDay.time(e.start) + " · ").foregroundStyle(Color.ink2) + Text(e.title).foregroundStyle(Color.ink1))
                            .font(.system(size: Typo.body)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 6)
                        Text(when).font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.calendar).fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Abrir o calendário")
                if let url = e.joinURL { JoinButton(url: url) }
                HoverGlyphButton(symbol: "xmark", size: 9, frame: 20, label: "Dispensar este aviso") { dismiss(e) }
                    .opacity(hovering ? 1 : 0).allowsHitTesting(hovering).help("Marcar como visto: some da faixa e da pílula")          // o lugar fica reservado: a faixa não pula com o mouse
            }
            .padding(.horizontal, 10).frame(height: UnifiedMetrics.meetingStrip)
            .contextMenu { Button("Marcar como visto", systemImage: "eye") { dismiss(e) } }
            .background(Color.calendar.opacity(hovering ? 0.22 : 0.16), in: RoundedRectangle(cornerRadius: Radius.card))
            .hoverFill(radius: Radius.card, fill: 0) { hovering = $0 }
            .animation(Hover.ease, value: hovering)
        }
    }

    private var when: String {
        switch calendar.moment {
        case .soon(_, let s): return CalendarDay.countdown(s)
        case .now(let e): return "até " + CalendarDay.time(e.end)
        default: return ""
        }
    }
}

/// O calendário aberto no notch (desenho A + 2 de 2026-11-17): ocupa o notch sozinho até fechar. Em cima, o dia escolhido, o atalho para o app
/// Calendário e o ✕; a fileira dos 7 dias a partir de hoje (ponto roxo nos dias com compromisso); embaixo, o dia: os de dia inteiro numa linha
/// e os compromissos (6 à vista, o resto rola).
struct CalendarWeekPanel: View {
    let calendar: CalendarNotch
    let select: (Int) -> Void
    let pick: (Date) -> Void
    let toggleMonth: () -> Void
    let moveMonth: (Int) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(calendar.day.map { CalendarDay.dayHeading($0.date, now: calendar.now) } ?? "").font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink2)
                Spacer(minLength: 6)
                HoverLink(text: calendar.month == nil ? "Mês" : "Semana", action: toggleMonth)
                HoverGlyphButton(symbol: "xmark", size: 9, frame: 20, label: "Fechar o calendário", action: close)
            }
            .padding(.horizontal, 6).frame(height: UnifiedMetrics.panelTitle)
            VStack(spacing: UnifiedMetrics.rowGap) {
                if let month = calendar.month { monthGrid(month) } else { weekStrip }
                if let day = calendar.day { dayList(day) }
            }
        }
        .padding(UnifiedMetrics.panelPad)
        .background(UnifiedMetrics.panelFill, in: RoundedRectangle(cornerRadius: Radius.panel))
    }

    private var weekStrip: some View {
        HStack(spacing: 2) {
            ForEach(Array(calendar.week.enumerated()), id: \.offset) { i, d in
                WeekDayButton(day: d, today: i == 0, selected: i == calendar.selected) { select(i) }
            }
        }
        .frame(height: UnifiedMetrics.weekRow)
    }

    /// O mês: a barra "‹ novembro 2026 ›", os dias da semana e uma linha por semana.
    @ViewBuilder private func monthGrid(_ m: CalendarNotch.Month) -> some View {
        HStack(spacing: 4) {
            HoverGlyphButton(symbol: "chevron.left", size: 9, frame: 20, label: "Mês anterior") { moveMonth(-1) }
            Text(CalendarDay.monthTitle(m.anchor)).font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.ink1).frame(maxWidth: .infinity)
            HoverGlyphButton(symbol: "chevron.right", size: 9, frame: 20, label: "Próximo mês") { moveMonth(1) }
        }
        .frame(height: UnifiedMetrics.monthNavRow)
        HStack(spacing: 2) {
            ForEach(Array((m.grid.first ?? []).enumerated()), id: \.offset) { _, c in
                Text(CalendarDay.weekdayShort(c.date)).font(.system(size: 9.5, weight: .medium)).textCase(.uppercase).foregroundStyle(Color.ink3).frame(maxWidth: .infinity)
            }
        }
        .frame(height: UnifiedMetrics.monthHeadRow)
        ForEach(Array(m.grid.enumerated()), id: \.offset) { _, week in
            HStack(spacing: 2) {
                ForEach(week, id: \.date) { c in
                    MonthDayButton(cell: c, today: Calendar.current.isDate(c.date, inSameDayAs: calendar.now),
                                   selected: Calendar.current.isDate(c.date, inSameDayAs: m.picked)) { pick(c.date) }
                }
            }
            .frame(height: UnifiedMetrics.monthCellRow)
        }
    }

    /// O dia escolhido: os de dia inteiro numa linha e os compromissos (6 à vista na semana, 3 no mês; o resto rola).
    @ViewBuilder private func dayList(_ day: CalendarDay.Day) -> some View {
        if !day.allDay.isEmpty {
            Text("Dia todo · " + day.allDay.map(\.title).joined(separator: " · ")).font(.system(size: Typo.caption)).foregroundStyle(Color.ink2).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.allDayRow)
        }
        if day.isEmpty {
            Text("Nada neste dia").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).frame(height: UnifiedMetrics.emptyRow)
        } else if day.timed.count > calendar.shownLimit {
            ScrollingRows(height: CalendarNotch.listScrollHeight(calendar.shownLimit)) { ForEach(day.timed) { CalendarEventRow(event: $0, now: calendar.now) } }
        } else {
            ForEach(day.timed) { CalendarEventRow(event: $0, now: calendar.now) }
        }
    }
}

/// Um dia na grade do mês: o número (roxo em hoje) e um ponto se tem compromisso. Os dias do mês vizinho ficam apagados.
struct MonthDayButton: View {
    let cell: CalendarDay.Cell
    let today: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text("\(Calendar.current.component(.day, from: cell.date))").font(.system(size: Typo.body, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(today ? Color.calendar : (selected ? Color.ink1 : (cell.inMonth ? Color.ink2 : Color.ink3.opacity(0.55))))
                Circle().fill(Color.calendar).frame(width: 4, height: 4).opacity(cell.hasEvents ? (cell.inMonth ? 0.8 : 0.4) : 0)
            }
            .frame(maxWidth: .infinity).frame(height: UnifiedMetrics.monthCellRow)
            .background(selected ? Color.white.opacity(0.12) : (hovering ? Color.white.opacity(0.06) : .clear), in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(radius: Radius.control, fill: 0) { hovering = $0 }
        .animation(Hover.ease, value: hovering)
        .accessibilityLabel(CalendarDay.dayTitle(cell.date) + (cell.hasEvents ? ", com compromissos" : ", sem compromissos"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Um dia na fileira da semana: a abreviação, o número (roxo em hoje) e um ponto se o dia tem compromisso. O escolhido ganha fundo.
struct WeekDayButton: View {
    let day: CalendarDay.Day
    let today: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(CalendarDay.weekdayShort(day.date)).font(.system(size: 9.5, weight: .medium)).textCase(.uppercase).foregroundStyle(Color.ink3)
                Text("\(Calendar.current.component(.day, from: day.date))").font(.system(size: Typo.body, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(today ? Color.calendar : (selected ? Color.ink1 : Color.ink2))
                Circle().fill(Color.calendar).frame(width: 4, height: 4).opacity(day.isEmpty ? 0 : 0.8)
            }
            .frame(maxWidth: .infinity).frame(height: UnifiedMetrics.weekRow)
            .background(selected ? Color.white.opacity(0.12) : (hovering ? Color.white.opacity(0.06) : .clear), in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(radius: Radius.control, fill: 0) { hovering = $0 }
        .animation(Hover.ease, value: hovering)
        .accessibilityLabel(CalendarDay.dayTitle(day.date) + (day.isEmpty ? ", sem compromissos" : ", \(day.allDay.count + day.timed.count) compromissos"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Uma linha do dia: o filete na cor da agenda, a hora, o título e a duração (ou "até 15:00" em andamento), e "Entrar" quando faz sentido.
struct CalendarEventRow: View {
    let event: CalendarEvent
    let now: Date
    @State private var hovering = false

    private var past: Bool { event.end <= now }
    private var running: Bool { event.start <= now && event.end > now }
    private var soon: Bool { !running && event.start > now && event.start.timeIntervalSince(now) <= CalendarDay.stripWindow }

    private var barColor: Color { running ? Color.calendar : (event.colorHex.flatMap(AzureTypeColor.color(hex:)) ?? Color.ink3) }
    private var meta: String { running ? "até " + CalendarDay.time(event.end) : CalendarDay.duration(event) }
    private var fill: Color { running ? Color.calendar.opacity(0.14) : (hovering ? Color.white.opacity(0.06) : Color.clear) }
    private var tip: String {
        let span: String = CalendarDay.time(event.start) + "–" + CalendarDay.time(event.end)
        return event.calendar.isEmpty ? span : event.calendar + " · " + span
    }

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5).fill(barColor).frame(width: 3, height: 15)
            Text(CalendarDay.time(event.start)).font(.system(size: Typo.body)).monospacedDigit().foregroundStyle(Color.ink2).frame(width: 38, alignment: .leading)
            Text(event.title).font(.system(size: Typo.body)).foregroundStyle(Color.ink1).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            Text(meta).font(.system(size: Typo.meta)).foregroundStyle(running ? Color.calendar : Color.ink3).fixedSize()
            if let url = event.joinURL, running || soon { JoinButton(url: url, filled: running) }
        }
        .padding(.horizontal, 6).frame(height: UnifiedMetrics.azureRow)
        .background(fill, in: RoundedRectangle(cornerRadius: Radius.control))
        .opacity(past ? 0.45 : 1)
        .hoverFill(radius: Radius.control, fill: 0) { hovering = $0 }
        .help(tip)
    }
}

/// O calendário no rodapé: o próximo quando ainda falta mais de 1 h ("14:00 Refinamento", "amanhã 09:30 Daily"), que abre o dia;
/// ou "sem acesso", que leva aos Ajustes do Sistema.
struct CalendarFootnote: View {
    let calendar: CalendarNotch
    let onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button { if calendar.access == .denied { CalendarStore.openPrivacySettings() } else { onToggle() } } label: {
            HStack(spacing: 4) {
                Image(systemName: "calendar").font(.system(size: 9, weight: .semibold))
                Text(text).lineLimit(1).truncationMode(.tail)
            }
            .font(.system(size: Typo.caption)).foregroundStyle(hovering ? Color.ink1 : Color.ink2)
            .frame(maxWidth: 200, alignment: .trailing).layoutPriority(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverFill(radius: Radius.control, fill: 0) { hovering = $0 }
        .animation(Hover.ease, value: hovering)
        .help(calendar.access == .denied ? "O Filchr não tem acesso ao Calendário: abrir os Ajustes do Sistema" : "Abrir o calendário")
    }

    private var text: String {
        if calendar.access == .denied { return "sem acesso" }
        guard case .later(let e, let tomorrow) = calendar.moment else { return "" }
        return (tomorrow ? "amanhã " : "") + CalendarDay.time(e.start) + " " + e.title
    }
}


/// A linha que abre e fecha as conversas recentes no painel Agora.
struct RecentsToggle: View {
    let count: Int
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
            Text("Conversas recentes").font(.system(size: Typo.meta))
            Spacer(minLength: 6)
            Text("\(count)").font(.system(size: Typo.caption)).monospacedDigit().padding(.horizontal, 7)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .foregroundStyle(hovering || open ? Color.ink1 : Color.ink2)
        .padding(.horizontal, 10).frame(height: UnifiedMetrics.recentsToggle)
        .background(Color.white.opacity(hovering ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: Radius.card))
        .contentShape(Rectangle()).onHover { hovering = $0 }.onTapGesture(perform: action).pointerCursor()
        .animation(Hover.ease, value: hovering)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("Conversas recentes, \(count), \(open ? "aberto" : "recolhido")")
    }
}

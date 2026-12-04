import SwiftUI

/// As três áreas da aba "Repos".
enum CIArea: String, CaseIterable, Equatable {
    case board, prs, pipelines            // a ordem do seletor
    var title: String { switch self { case .prs: return "PRs"; case .pipelines: return "Pipelines"; case .board: return "Board" } }
}

/// Como cada item de PR ou pipeline se apresenta (cor, rótulo, idade). Puro: testado sem tela.
enum CITone: Equatable { case bad, warn, ok, info, neutral }

struct CIBadge: Equatable { let text: String; let tone: CITone }

enum CIPresentation {
    /// O selo de um PR meu, do mais urgente para o menos: rejeitado, conflito, aguardando o autor, aprovado, rascunho.
    static func myPullRequestBadge(_ pr: PullRequestSummary) -> CIBadge {
        if pr.votes.rejected > 0 { return CIBadge(text: "rejeitado", tone: .bad) }
        if pr.hasMergeConflicts { return CIBadge(text: "conflito", tone: .warn) }
        if pr.votes.waitingForAuthor > 0 { return CIBadge(text: "aguarda você", tone: .warn) }
        if pr.isDraft { return CIBadge(text: "rascunho", tone: .neutral) }
        switch pr.checksState {                       // aprovado com CI falhando não é "verde": o merge está bloqueado
        case .failed: return CIBadge(text: "CI falhou", tone: .bad)
        case .expired: return CIBadge(text: "CI expirou", tone: .bad)
        case .pending: return CIBadge(text: "CI rodando", tone: .info)
        case .passed, .none: break
        }
        if pr.votes.approved > 0 { return CIBadge(text: "\(pr.votes.approved) aprovado\(pr.votes.approved > 1 ? "s" : "")", tone: .ok) }
        return CIBadge(text: "em revisão", tone: .neutral)
    }

    static func reviewBadge(_ pr: PullRequestSummary, now: Date) -> CIBadge {
        if pr.iAmRequired { return CIBadge(text: "obrigatório", tone: .warn) }
        if now.timeIntervalSince(pr.createdAt) < 86_400 { return CIBadge(text: "novo", tone: .neutral) }
        return CIBadge(text: age(pr.createdAt, now: now), tone: .neutral)
    }

    static func runTone(_ s: PipelineState) -> CITone {
        switch s {
        case .failed: return .bad
        case .partial: return .warn
        case .succeeded: return .ok
        case .running, .queued: return .info
        case .canceled: return .neutral
        }
    }

    /// O que o seletor de áreas mostra numa área: quantos avisos ela tem e a gravidade do pior (erro = vermelho, o resto = âmbar). Nil: nada a mostrar.
    static func areaAttention(_ alerts: [CIAlert], area: CIArea) -> (count: Int, tone: CITone)? {
        let mine = alerts.filter { $0.kind.area == area }
        guard !mine.isEmpty else { return nil }
        return (mine.count, mine.contains { $0.state == .error } ? .bad : .warn)
    }

    /// Quão parado está um item na etapa em que está (os limites são dos Ajustes: padrão 2 e 7 dias).
    static func staleLevel(_ item: WorkItemSummary, now: Date, settings: BoardSettings) -> StaleLevel {
        BoardStages.staleLevel(days: item.daysInState(now: now), staleDays: settings.staleDays, criticalDays: settings.criticalDays)
    }
    static func staleTone(_ level: StaleLevel) -> CITone { level == .critical ? .bad : (level == .stale ? .warn : .neutral) }

    /// O selo de um item: o que pede você vem antes de "sem PR" (só em revisão) e de "parado"/"crítico". Posse não tem selo: o realce da linha já diz.
    static func itemBadge(_ item: WorkItemSummary, now: Date, settings: BoardSettings = BoardSettings()) -> CIBadge? {
        if item.needsMyReview { return CIBadge(text: "você revisa", tone: .warn) }
        if item.linkedPRCount == 0, item.state.caseInsensitiveCompare(settings.reviewState) == .orderedSame { return CIBadge(text: "sem PR", tone: .neutral) }
        switch staleLevel(item, now: now, settings: settings) {
        case .critical: return CIBadge(text: "crítico", tone: .bad)
        case .stale: return CIBadge(text: "parado", tone: .warn)
        case .none: return nil
        }
    }

    /// O que marca uma linha do board como "acabou de acontecer": item novo no meu nome ou item que acabou de entrar em revisão.
    enum ItemMarker: Equatable { case new, enteredReview }

    /// As marcas dos itens a partir dos avisos ativos (o id do aviso carrega o número do item: "ci.item.4602.review").
    static func itemMarkers(_ alerts: [CIAlert]) -> [Int: ItemMarker] {
        var out: [Int: ItemMarker] = [:]
        for a in alerts where a.kind == .newItem || a.kind == .itemInReview {
            let parts = a.id.split(separator: ".")
            guard parts.count == 4, let n = Int(parts[2]) else { continue }
            if out[n] == nil || a.kind == .itemInReview { out[n] = a.kind == .newItem ? .new : .enteredReview }
        }
        return out
    }

    /// O selo de um item com a marca de "novo": o aviso vira marca na própria linha, em vez de uma segunda linha repetida em "Avisos".
    static func markedBadge(_ base: CIBadge?, marker: ItemMarker?) -> CIBadge? {
        guard let marker else { return base }
        switch marker {
        case .new: return CIBadge(text: "novo", tone: .neutral)
        case .enteredReview: return CIBadge(text: base.map { "novo · \($0.text)" } ?? "novo", tone: base?.tone ?? .warn)
        }
    }

    /// Os avisos da lista "Avisos" de uma área. No Board os de item (novo, em revisão) não repetem a linha do próprio item: viram marca nela.
    static func panelAlerts(_ alerts: [CIAlert], area: CIArea) -> [CIAlert] {
        alerts.filter { $0.kind.area == area && !(area == .board && ($0.kind == .newItem || $0.kind == .itemInReview)) }
    }

    /// A linha de um PR ligado a um item: autor, o meu voto e o build.
    static func linkedPullRequestLine(_ pr: PullRequestSummary, build: PipelineRunSummary?) -> String {
        var parts = [pr.author]
        if pr.waitsForMyReview { parts.append("espera você") }
        else if let v = pr.myVote, v >= 5 { parts.append("você aprovou") }
        else if pr.authorIsMe { parts.append("seu PR") }
        if let b = build { parts.append("build \(b.state.label)") }
        return parts.joined(separator: " · ")
    }

    /// A última execução de cada pipeline em cada branch, da mais nova para a mais antiga (execuções antigas já superadas não aparecem).
    static func latestRuns(_ runs: [PipelineRunSummary]) -> [PipelineRunSummary] {
        var seen = Set<String>(), out: [PipelineRunSummary] = []
        for r in runs.sorted(by: { $0.queuedAt > $1.queuedAt }) where seen.insert("\(r.project)|\(r.definition)|\(r.branch)").inserted { out.append(r) }
        return out
    }

    /// O que a aba Pipelines mostra das minhas execuções, sem a sobra: o que pede atenção (falhou, rodando, na fila) e os OK recentes, só dos PRs que
    /// ainda estão abertos. O resto (OK antigos, execuções de PRs já fechados) fica de fora e só entra na contagem.
    struct PipelineView: Equatable {
        var attention: [PipelineRunSummary] = []
        var recentOK: [PipelineRunSummary] = []
        var hidden = 0
    }

    static func pipelineView(_ snap: CISnapshot, now: Date, okWindow: TimeInterval = 86_400) -> PipelineView {
        let openPRs = Set(snap.myPullRequests.map(\.number))
        var v = PipelineView()
        for run in latestRuns(snap.myRuns) {
            if let n = run.pullRequestNumber, !openPRs.contains(n) { v.hidden += 1; continue }           // o PR já foi fechado ou completado
            switch run.state {
            case .failed, .partial, .running, .queued: v.attention.append(run)
            case .succeeded, .canceled:
                if now.timeIntervalSince(run.finishedAt ?? run.queuedAt) <= okWindow { v.recentOK.append(run) } else { v.hidden += 1 }
            }
        }
        let rank: (PipelineRunSummary) -> Int = { $0.state == .failed ? 0 : ($0.state == .partial ? 1 : ($0.state == .running ? 2 : 3)) }
        v.attention.sort { (rank($0), $1.queuedAt) < (rank($1), $0.queuedAt) }
        return v
    }

    /// O que o Board mostra: os itens por etapa na ordem do fluxo, os resolvidos recolhidos e quantos itens de outras pessoas o "Só meus" esconde.
    struct BoardLayout: Equatable { var groups: [StageGroup]; var parked: [WorkItemSummary]; var hiddenOthers: Int }

    /// "Só meus": os itens no meu nome, em qualquer etapa. Sem o filtro, mais os do time nas etapas escolhidas. Os estados "resolvidos" vão para o recolhido.
    static func boardLayout(_ board: BoardSnapshot, settings: BoardSettings, onlyMine: Bool) -> BoardLayout {
        func named(_ state: String, in list: [String]) -> Bool { list.contains { $0.caseInsensitiveCompare(state) == .orderedSame } }
        var items = board.myItems
        if !onlyMine {
            let have = Set(items.map(\.number))
            items += board.teamItems.filter { !have.contains($0.number) && named($0.state, in: settings.teamStages) }
        }
        let parked = items.filter { named($0.state, in: settings.resolvedStates) }
        let active = items.filter { !named($0.state, in: settings.resolvedStates) }
        let hidden = onlyMine ? board.teamItems.filter { !$0.assignedToMe }.count : 0
        return BoardLayout(groups: BoardStages.groups(active, order: board.stageOrder(manual: settings.stageOrder)), parked: parked, hiddenOthers: hidden)
    }

    /// "Para revisar": com o board, os PRs ligados a itens em revisão que esperam o meu voto; o resto dos pedidos vai para "Outros pedidos".
    /// Sem o board (a leitura falhou), vale a lista de revisores de antes.
    static func reviewLists(_ snap: CISnapshot) -> (primary: [PullRequestSummary], others: [PullRequestSummary]) {
        let waiting = snap.reviewsWaitingForMe
        guard let board = snap.board else { return (waiting, []) }
        var seen = Set<String>(), primary: [PullRequestSummary] = []
        for item in board.reviewItems.sorted(by: { $0.stateChangedAt > $1.stateChangedAt }) {
            for pr in item.linkedPRs where pr.waitsForMyReview && seen.insert(pr.id).inserted { primary.append(pr) }
        }
        return (primary, waiting.filter { !seen.contains($0.id) })
    }

    /// Uma pessoa que atua num item: o responsável, os autores dos PRs ligados e os revisores, com o papel de cada um.
    struct Actor: Equatable { let name: String; let isMe: Bool; var roles: [String] }

    /// Quem atua num item (eu primeiro, depois quem tem mais papéis). O Azure não diz "quem está olhando agora": isto é o que ele registra.
    static func actors(of item: WorkItemSummary) -> [Actor] {
        var order: [String] = [], byName: [String: Actor] = [:]
        func add(_ name: String, isMe: Bool, role: String) {
            guard !name.isEmpty else { return }
            if byName[name] == nil { byName[name] = Actor(name: name, isMe: isMe, roles: []); order.append(name) }
            byName[name]!.roles.append(role)
        }
        if let a = item.assignedTo { add(a, isMe: item.assignedToMe, role: "responsável") }
        for pr in item.linkedPRs {
            add(pr.author, isMe: pr.authorIsMe, role: "autor do #\(pr.number)")
            for r in pr.reviewers {
                let role: String
                switch r.vote {
                case 5...: role = "aprovou o #\(pr.number)"
                case -5: role = "pediu mudanças no #\(pr.number)"
                case ..<(-5): role = "rejeitou o #\(pr.number)"
                default: role = pr.isDraft ? "revisor do #\(pr.number) (rascunho)" : "pendente no #\(pr.number)"
                }
                add(r.name, isMe: r.isMe, role: role)
            }
        }
        return order.compactMap { byName[$0] }.sorted { a, b in
            if a.isMe != b.isMe { return a.isMe }
            return a.roles.count != b.roles.count ? a.roles.count > b.roles.count : a.name < b.name
        }
    }

    /// Os selos de uma pasta de Projetos a partir dos PRs do repositório dela: os meus PRs abertos (pela pior situação) e os que espero revisar.
    static func projectBadges(repo: String, snap: CISnapshot, now: Date = Date()) -> [(badge: CIBadge, url: URL?)] {
        let key = repo.lowercased()
        var out: [(CIBadge, URL?)] = []
        let mine = snap.myPullRequests.filter { $0.repo.lowercased() == key }
        if !mine.isEmpty {
            let badges = mine.map { ($0, myPullRequestBadge($0)) }
            let worst = badges.first { $0.1.tone == .bad } ?? badges.first { $0.1.tone == .warn } ?? badges.first
            let tone: CITone = badges.contains { $0.1.tone == .bad } ? .bad : (badges.contains { $0.1.tone == .warn } ? .warn : (badges.contains { $0.1.tone == .ok } ? .ok : .neutral))
            out.append((CIBadge(text: "PR \(mine.count)", tone: tone), worst?.0.url))
        }
        let review = reviewLists(snap).primary.filter { $0.repo.lowercased() == key }
        if !review.isEmpty { out.append((CIBadge(text: "revisar \(review.count)", tone: .warn), review[0].url)) }
        return out.map { (badge: $0.0, url: $0.1) }
    }

    /// "agora", "há 12 min", "há 3 h", "há 2 d".
    static func age(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<60: return "agora"
        case ..<3_600: return "há \(Int(s / 60)) min"
        case ..<86_400: return "há \(Int(s / 3_600)) h"
        default: return "há \(Int(s / 86_400)) d"
        }
    }

    /// A organização que o `az devops configure -l` imprime ("organization = https://dev.azure.com/minha-org") ou o endereço antigo (minha-org.visualstudio.com).
    static func organization(fromAzConfig text: String) -> String? {
        for line in text.split(separator: "\n") where line.contains("organization") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            return organization(fromURL: line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func organization(fromURL raw: String) -> String? {
        guard let url = URL(string: raw), let host = url.host else { return nil }
        if host == "dev.azure.com" { return url.pathComponents.dropFirst().first.flatMap { $0.isEmpty ? nil : $0 } }
        if host.hasSuffix(".visualstudio.com") { return String(host.dropLast(".visualstudio.com".count)) }
        return nil
    }
}

extension CITone {
    var color: Color {
        switch self {
        case .bad: return .bad
        case .warn: return .warn
        case .ok: return .ok
        case .info: return .info
        case .neutral: return .white.opacity(Ink.secondary)
        }
    }
}

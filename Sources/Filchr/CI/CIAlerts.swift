import Foundation

/// Quais tipos de alerta de CI estão ligados (Ajustes).
struct CIAlertSettings: Equatable {
    var build = true, votes = true, conflicts = true, ready = true, comments = true, approvals = true, sound = true
    var itemInReview = true, newItem = true
    init() {}
    init(_ s: LayoutSettings) {
        build = s.ciAlertBuild; votes = s.ciAlertVotes; conflicts = s.ciAlertConflicts; ready = s.ciAlertReady
        comments = s.ciAlertComments; approvals = s.ciAlertApprovals; sound = s.ciAlertSound
        itemInReview = s.ciAlertItemInReview; newItem = s.ciAlertNewItem
    }
}

/// Um aviso de CI. O id é estável: ver o mesmo estado duas vezes não repete o aviso.
struct CIAlert: Identifiable, Equatable {
    enum Kind: String { case buildFailed, checkFailed, changesRequested, conflict, ready, comments, approval, itemInReview, newItem
        var symbol: String { switch self { case .buildFailed, .checkFailed: return "xmark.octagon"; case .changesRequested: return "arrow.uturn.backward.circle"; case .conflict: return "exclamationmark.triangle"
            case .ready: return "checkmark.circle"; case .comments: return "bubble.left"; case .approval: return "hourglass"
            case .itemInReview: return "arrow.triangle.pull"; case .newItem: return "plus.circle" } }
        /// A área da aba onde o aviso vive (o ponto no seletor).
        /// Notícia, não pendência: basta olhar para dar por vista. Falha, conflito, pedido de mudança e aprovação continuam até a causa sumir ou você dispensar.
        var isNews: Bool { switch self { case .newItem, .itemInReview, .ready, .comments: return true; default: return false } }
        var area: CIArea { switch self { case .buildFailed, .approval: return .pipelines; case .itemInReview, .newItem: return .board; default: return .prs } }

        /// Onde o aviso aparece no notch (ADR 2026-11-16): o que é pendência vira cartão na pílula fechada; o que é notícia passa pela faixa;
        /// PR pronto e comentário novo não interrompem (ficam só na contagem do app). Todos, menos os "só no app", contam na aba Repos.
        enum NotchSurface: Equatable { case card, ticker, appOnly }
        var notchSurface: NotchSurface {
            switch self {
            case .ready, .comments: return .appOnly
            case .buildFailed, .approval: return .appOnly          // pipeline fica só no app (2026-11-16): o notch mostra o board no seu nome e os PRs
            case .newItem, .itemInReview: return .ticker
            case .checkFailed, .changesRequested, .conflict: return .card
            }
        }
        var notifiesInNotch: Bool { notchSurface != .appOnly }
    }
    let id: String
    let kind: Kind
    let title: String
    let detail: String
    let url: URL?
    let since: Date

    /// O que o aviso espera de você. "Pronto" é só uma boa notícia (verde, silenciosa).
    var state: UIState { kind == .ready ? .done : (kind == .buildFailed || kind == .checkFailed ? .error : .needsYou) }
    var type: AlertType { kind == .ready ? .done : .error }       // o tipo "erro de CI" do contrato; o estado é quem diz se é erro ou "precisa de você"
    var makesSound: Bool { soundKind != nil }
    /// O som: falhas tocam o grave; "item para revisar" toca o suave; o resto é silencioso.
    var soundKind: AlertKind? {
        switch kind {
        case .ready, .newItem, .comments, .buildFailed, .approval: return nil          // notícia e o que fica só no app (inclusive o pipeline) não tocam
        case .itemInReview: return .approval
        default: return .error
        }
    }
    static let lifetime: TimeInterval = 86_400

    func with(since: Date) -> CIAlert { CIAlert(id: id, kind: kind, title: title, detail: detail, url: url, since: since) }
}

/// O que o rastreador lembra entre execuções do app: sem isto, todo reinício refaz a "linha de base silenciosa" e um build que falhou com o app fechado nunca avisa.
struct CIAlertMemory: Codable, Equatable {
    var active: Set<String> = []               // avisos levantados e ainda à vista na última leitura
    var activeSince: [String: Date]? = nil     // desde quando cada um vale: sem isto, cada reinício do app recomeçava as 24 h e o aviso nunca saía
    var quiet: Set<String> = []                // valiam desde a linha de base: continuam em silêncio
    var dismissed: Set<String> = []
    var knownItems: [Int]? = nil               // números dos itens do board no meu nome
    var commentCounts: [String: Int] = [:]     // conversas abertas por PR
    var savedAt = Date()
    static let maxAge: TimeInterval = 7 * 86_400
    static let key = "filchr.ci.alertMemory.v1"
    static func load(from d: UserDefaults, now: Date = Date()) -> CIAlertMemory? {
        guard let m = d.data(forKey: key).flatMap({ try? JSONDecoder().decode(CIAlertMemory.self, from: $0) }), now.timeIntervalSince(m.savedAt) < maxAge else { return nil }
        return m
    }
    func save(to d: UserDefaults) { d.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Decide quais avisos existem a partir de leituras sucessivas. Puro: não sabe de rede nem de tela.
///
/// Regras (ver o desenho de CI): o aviso é por MUDANÇA, não por estado. A primeira leitura só registra o que já era assim (em silêncio);
/// só o que muda depois vira aviso. Um aviso some quando a causa some. Dispensar esconde até a causa sumir e voltar.
struct CIAlertTracker {
    private(set) var previous: CISnapshot?
    private var active: [String: CIAlert] = [:]
    private var quiet: Set<String> = []              // já valia na primeira leitura: não avisa enquanto a causa durar
    private var dismissed: Set<String> = []
    private var commentsRaised: Set<String> = []     // PRs cujo aumento de comentários já avisou e ainda tem conversa aberta
    private var previousBoard: BoardSnapshot?
    private var newItemsRaised: Set<Int> = []         // itens que apareceram no meu nome depois da primeira leitura
    private var restored: CIAlertMemory?               // lembrança da execução anterior, usada só até a primeira leitura desta

    init() {}
    init(memory: CIAlertMemory?) {
        restored = memory
        dismissed = memory?.dismissed ?? []
    }

    /// O que guardar para a próxima execução.
    func memory(now: Date) -> CIAlertMemory {
        CIAlertMemory(active: Set(active.keys), activeSince: active.mapValues(\.since), quiet: quiet, dismissed: dismissed.intersection(active.keys), knownItems: previousBoard.map { $0.myItems.map(\.number) },
                      commentCounts: Dictionary(uniqueKeysWithValues: (previous?.myPullRequests ?? []).map { ($0.id, $0.openComments) }), savedAt: now)
    }

    /// Os avisos à vista, do mais novo para o mais antigo.
    func visible(now: Date) -> [CIAlert] {
        active.values.filter { !dismissed.contains($0.id) && now.timeIntervalSince($0.since) < CIAlert.lifetime }.sorted { $0.since > $1.since }
    }

    mutating func dismiss(_ id: String) { if active[id] != nil { dismissed.insert(id) } }

    /// Lê um retrato novo. Devolve os avisos que SURGIRAM agora (para o som), na ordem em que surgiram.
    @discardableResult
    mutating func ingest(_ snap: CISnapshot, settings: CIAlertSettings, now: Date) -> [CIAlert] {
        let memory = previous == nil ? restored : nil           // só a primeira leitura desta execução olha a lembrança da anterior
        let isFirst = previous == nil && memory == nil
        let boardBaseline = snap.board != nil && previousBoard == nil && memory?.knownItems == nil          // a primeira leitura do board pode vir depois da primeira leitura geral
        var holding: [String: CIAlert] = [:]                  // a causa vale agora
        var alwaysLoud = Set<String>()                        // avisa mesmo na primeira leitura (já é algo a fazer)

        let runsByKey = Dictionary(grouping: snap.myRuns, by: { "\($0.project)|\($0.definition)|\($0.branch)" })
        for (key, runs) in runsByKey where settings.build {
            guard let latest = runs.max(by: { $0.queuedAt < $1.queuedAt }), latest.state == .failed else { continue }
            let id = "ci.build.\(key)"
            holding[id] = CIAlert(id: id, kind: .buildFailed, title: "Build falhou · \(latest.branch)", detail: "\(latest.definition) · \(latest.repo) · \(latest.number)",
                                  url: latest.url, since: latest.finishedAt ?? latest.queuedAt)
        }

        let prevByID = Dictionary(uniqueKeysWithValues: (previous?.myPullRequests ?? []).map { ($0.id, $0) })
        var openIDs = Set<String>()
        for pr in snap.myPullRequests {
            openIDs.insert(pr.id)
            let label = "PR #\(pr.number)", detail = "\(pr.repo) · \(pr.title)"
            if settings.build, let c = pr.blockingCheck {                       // o CI do PR (validação de build) falhou ou expirou
                let why = c.status == .rejected || c.status == .broken ? "falhou" : "expirou: reenfileire"
                holding["ci.pr.\(pr.id).check"] = CIAlert(id: "ci.pr.\(pr.id).check", kind: .checkFailed, title: "\(label) · CI \(why)", detail: "\(c.name) · \(pr.repo) · \(pr.title)", url: pr.url, since: now)
            }
            if settings.votes, pr.votes.rejected > 0 || pr.votes.waitingForAuthor > 0 {
                holding["ci.pr.\(pr.id).changes"] = CIAlert(id: "ci.pr.\(pr.id).changes", kind: .changesRequested,
                    title: pr.votes.rejected > 0 ? "\(label) rejeitado" : "\(label) aguarda você", detail: detail, url: pr.url, since: now)
            }
            if settings.conflicts, pr.hasMergeConflicts {
                holding["ci.pr.\(pr.id).conflict"] = CIAlert(id: "ci.pr.\(pr.id).conflict", kind: .conflict, title: "\(label) com conflito de merge", detail: detail, url: pr.url, since: now)
            }
            if settings.ready, Self.isReady(pr, runs: snap.myRuns) {
                holding["ci.pr.\(pr.id).ready"] = CIAlert(id: "ci.pr.\(pr.id).ready", kind: .ready, title: "\(label) aprovado e pronto", detail: detail, url: pr.url, since: now)
            }
            if settings.comments {
                let before = prevByID[pr.id]?.openComments ?? memory?.commentCounts[pr.id]
                if pr.openComments == 0 { commentsRaised.remove(pr.id) }
                else if let before, pr.openComments > before { commentsRaised.insert(pr.id) }
                if commentsRaised.contains(pr.id) {
                    holding["ci.pr.\(pr.id).comments"] = CIAlert(id: "ci.pr.\(pr.id).comments", kind: .comments,
                        title: "\(label) com \(pr.openComments) conversa\(pr.openComments > 1 ? "s" : "") aberta\(pr.openComments > 1 ? "s" : "")", detail: detail, url: pr.url, since: now)
                }
            }
        }
        commentsRaised = commentsRaised.intersection(openIDs)

        if settings.approvals {
            for a in snap.pendingApprovals {
                let id = "ci.approval.\(a.id)"
                holding[id] = CIAlert(id: id, kind: .approval, title: "Aprovação de ambiente esperando você", detail: "\(a.pipeline) · \(a.project)", url: a.url, since: a.createdAt == .distantPast ? now : a.createdAt)
                alwaysLoud.insert(id)
            }
        }

        // Board: item que entrou em revisão (e é meu ou tem PR esperando o meu voto) e item novo no meu nome.
        if let board = snap.board {
            let firstBoard = previousBoard == nil && memory?.knownItems == nil
            if settings.itemInReview {
                for item in board.reviewItems where item.assignedToMe || item.needsMyReview {
                    let id = "ci.item.\(item.number).review"
                    let mine = item.linkedPRs.filter(\.waitsForMyReview)
                    let who = item.assignedToMe ? "atribuído a você" : "você revisa \(mine.count) PR\(mine.count > 1 ? "s" : "")"
                    let entered = now.timeIntervalSince(item.stateChangedAt) < 86_400
                    holding[id] = CIAlert(id: id, kind: .itemInReview, title: "Item #\(item.number) em revisão", detail: "\(item.title) · \(who)",
                                          url: mine.count == 1 ? mine[0].url : item.url, since: firstBoard ? item.stateChangedAt : now)
                    if firstBoard && entered { alwaysLoud.insert(id) }          // entrou nas últimas 24 h, com o app fechado: ainda vale avisar
                }
            }
            if settings.newItem {
                let known = previousBoard.map { Set($0.myItems.map(\.number)) } ?? Set(memory?.knownItems ?? [])
                for item in board.myItems where !firstBoard && !known.contains(item.number) { newItemsRaised.insert(item.number) }
                newItemsRaised = newItemsRaised.intersection(Set(board.myItems.map(\.number)))
                for item in board.myItems where newItemsRaised.contains(item.number) {
                    let id = "ci.item.\(item.number).new"
                    holding[id] = CIAlert(id: id, kind: .newItem, title: "Novo item no seu nome · #\(item.number)", detail: "\(item.title) · \(item.state)", url: item.url, since: now)
                }
            }
            previousBoard = board
        } else {                                                    // a leitura do board falhou: o que já avisava continua valendo
            for (id, a) in active where a.kind == .itemInReview || a.kind == .newItem { holding[id] = a }
        }

        // Quem tinha causa e não tem mais, some (e volta a poder avisar se a causa voltar).
        for id in Array(active.keys) where holding[id] == nil { active[id] = nil; dismissed.remove(id) }
        quiet = quiet.filter { holding[$0] != nil }

        var raised: [CIAlert] = []
        for (id, alert) in holding.sorted(by: { $0.key < $1.key }) {
            if active[id] != nil { continue }                 // já avisou
            if quiet.contains(id) { continue }
            if let memory {                                    // conhecido antes de o app fechar: volta como estava, sem som
                if memory.active.contains(id) { active[id] = alert.with(since: memory.activeSince?[id] ?? alert.since); continue }
                if memory.quiet.contains(id) { quiet.insert(id); continue }
            }
            let isBoardAlert = alert.kind == .itemInReview || alert.kind == .newItem
            if (isFirst || (boardBaseline && isBoardAlert)) && !alwaysLoud.contains(id) { quiet.insert(id); continue }
            active[id] = alert; raised.append(alert)
        }
        previous = snap; restored = nil
        return raised.sorted { $0.since < $1.since }
    }

    /// Aprovado por alguém, ninguém pediu mudança, sem conflito, fora de rascunho e sem build meu falhando nem rodando.
    static func isReady(_ pr: PullRequestSummary, runs: [PipelineRunSummary]) -> Bool {
        guard pr.votes.approved > 0, pr.votes.rejected == 0, pr.votes.waitingForAuthor == 0, !pr.hasMergeConflicts, !pr.isDraft,
              pr.checksState == .none || pr.checksState == .passed else { return false }
        let latest = runs.filter { $0.pullRequestNumber == pr.number }.max(by: { $0.queuedAt < $1.queuedAt })
        return latest.map { $0.state == .succeeded || $0.state == .partial } ?? true
    }
}

/// O módulo de CI como fonte de alertas: guarda o rastreador, entrega os avisos à asa da pílula (pelo contrato de alerta) e à aba.
@MainActor
final class CIAlertSource: ObservableObject, AlertSource {
    @Published private(set) var visibleAlerts: [CIAlert] = []
    private var tracker: CIAlertTracker
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults; tracker = CIAlertTracker(memory: CIAlertMemory.load(from: defaults)) }
    var settings: () -> CIAlertSettings = { CIAlertSettings(Preferences.shared.settings) }
    var now: () -> Date = Date.init
    /// Chamado para cada aviso novo (o app decide aqui o cartão e o som: `soundKind` diz se toca).
    var onRaise: (CIAlert) -> Void = { _ in }

    func ingest(_ snap: CISnapshot) {
        let raised = tracker.ingest(snap, settings: settings(), now: now())
        visibleAlerts = tracker.visible(now: now())
        tracker.memory(now: now()).save(to: defaults)
        raised.forEach(onRaise)
    }

    /// Os Ajustes mudaram: reavalia com a última leitura, sem som.
    func reapply() {
        guard let last = tracker.previous else { return }
        tracker.ingest(last, settings: settings(), now: now())
        visibleAlerts = tracker.visible(now: now())
    }

    /// Abrir ou escolher um item marca o aviso dele como visto.
    func dismissItem(_ number: Int) {
        dismiss("ci.item.\(number).new"); dismiss("ci.item.\(number).review")
    }

    /// Os avisos que o notch mostra (aba Repos e contador): sem PR pronto e comentário novo.
    var notchAlerts: [CIAlert] { visibleAlerts.filter { $0.kind.notifiesInNotch } }

    /// A área ficou à vista: as notícias dela (item novo, em revisão, PR pronto, conversas) contam como vistas. Os problemas ficam.
    func markAreaSeen(_ area: CIArea) {
        let news = visibleAlerts.filter { $0.kind.area == area && $0.kind.isNews }
        guard !news.isEmpty else { return }
        news.forEach { tracker.dismiss($0.id) }
        visibleAlerts = tracker.visible(now: now())
        tracker.memory(now: now()).save(to: defaults)
    }

    func dismiss(_ id: String) {
        tracker.dismiss(id)
        visibleAlerts = tracker.visible(now: now())
    }

    var alerts: [Alert] {
        let perKind = Dictionary(grouping: visibleAlerts, by: \.kind).mapValues(\.count)          // a asa mostra quantos avisos do mesmo tipo esperam
        return notchAlerts.filter { $0.kind.notchSurface == .card }.map { a in          // só pendência fica na asa: notícia (item novo, em revisão) passa pela faixa e vai embora; PR pronto e comentário ficam só no app
            Alert(id: a.id, module: .ci, type: a.type, state: a.state, source: "Azure DevOps", title: a.title, caption: a.title, detail: a.detail,          // o cartão: o que aconteceu em cima, o detalhe embaixo
                  actions: [AlertAction(id: "dismiss", title: "Dispensar", symbol: "xmark", role: .dismiss), AlertAction(id: "open", title: "Abrir no Azure", symbol: "arrow.up.right.square"), AlertAction(id: "app", title: "Ver no app")], ref: a.id,
                  wing: WingSummary(glyph: a.kind.symbol, text: (perKind[a.kind] ?? 0) > 1 ? String(min(perKind[a.kind] ?? 0, 99)) : ""), since: a.since, expiresAt: a.since.addingTimeInterval(CIAlert.lifetime))
        }
    }
}

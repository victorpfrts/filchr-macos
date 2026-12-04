import SwiftUI

enum PillMode { case hidden, extended, mini, expanded, conversation }

/// Borda que pisca na pílula fechada.
enum BorderAlert { case attention, done }

@MainActor
final class SessionStore: ObservableObject {
    nonisolated static let tokenThreshold = 0.85
    static let doneLifetime: TimeInterval = 120        // concluída some da lista depois disto
    static let staleLifetime: TimeInterval = 2 * 3600  // sessão morta sem SessionEnd
    static let unseenLifetime: TimeInterval = 10 * 60  // o destaque de "concluiu" some sozinho depois disto
    static let activityLifetime: TimeInterval = 10 * 60   // sem eventos há mais que isto, deixa de contar como atividade

    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var usage: UsageInfo?
    /// Sobe a cada 15 s para as telas recalcularem o que depende da hora (uso da janela que reiniciou).
    @Published private(set) var clock = Date()

    /// Uso da janela de 5h agora: o último valor recebido, ou 0 se a janela já reiniciou.
    /// Há uso para mostrar no rodapé (e o interruptor dos Ajustes está ligado)?
    var showsUsageFootnote: Bool { usage != nil && Preferences.shared.settings.showUsageFootnote }
    /// A fase do limite do Claude (aviso, crítico, esgotado), ou nil se está tudo bem ou o dado está velho.
    var limit: UsageLimit? { UsageLimit.evaluate(usage, now: clock) }
    var fiveHourNow: Double? { usage?.effectiveFiveHour(now: clock) }
    var sevenDayNow: Double? { usage?.effectiveSevenDay(now: clock) }
    @Published private(set) var doneFlash = false
    /// Lista aberta com todas as sessões (toque em "+N mais"). Volta ao compacto quando a pílula recolhe.
    @Published var listShowsAll = false
    /// Sobe a cada conclusão: faz a pílula piscar de novo mesmo se a anterior ainda estiver no período de destaque.
    @Published private(set) var doneFlashCount = 0
    @Published var isExpanded = false {
        didSet {
            collapsedSince = isExpanded ? nil : .now       // o prazo de "parada" só corre com a pílula recolhida
            if !isExpanded { listShowsAll = false }
        }
    }
    @Published private(set) var isPinned = false        // prévia dos ajustes: a pílula não recolhe sozinha
    var keepOpen = false                                // tela cheia: a pílula não recolhe sozinha
    @Published private(set) var isTyping = false        // campo de texto com foco: não recolher
    @Published private(set) var pastedImages: [PastedImage] = []
    /// Aviso curto do anexo (ex.: limite atingido), mostrado no compositor por alguns segundos.
    @Published private(set) var attachNotice: String?
    static let maxImages = 5
    private var noticeTask: Task<Void, Never>?
    @Published private(set) var openedID: String?      // sessão cuja conversa está aberta
    @Published private(set) var historyReading: ConversationSummary?      // conversa antiga aberta em leitura (não é uma sessão viva)
    /// A conversa que estava aberta quando a pílula recolheu (nil se você tinha voltado à lista). Serve para reabrir na próxima vez.
    private(set) var lastOpenedID: String?

    /// Efeitos de atenção (som, haptic) ficam fora do domínio.
    var onAlert: ((AlertKind) -> Void)?
    private var suppressAlerts = false
    private func alert(_ k: AlertKind) { if !suppressAlerts { onAlert?(k) } }

    private let provider: SessionProvider
    private var tokensAlerted = false
    private var fieldFocused = false
    private var panelKey = false
    private var flashTask: Task<Void, Never>?
    private var pruneTimer: Timer?
    private var collapsedSince: Date? = .now
    /// Quanto tempo uma sessão concluída pode ficar parada antes de sair da pílula; nil = nunca. Vem dos Ajustes.
    var idleHideAfter: () -> TimeInterval? = { nil }

    /// Sessões que você removeu da lista, com a hora. Só voltam se tiverem atividade NOVA (evento depois dessa hora).
    private var dismissed: [String: Date]
    private let defaults: UserDefaults?
    private static let dismissedKey = "filchr.dismissed.v1"

    /// `defaults` guarda as sessões removidas entre aberturas do app; nil (testes) não persiste nada.
    init(provider: SessionProvider, defaults: UserDefaults? = nil) {
        self.provider = provider
        self.defaults = defaults
        let saved = defaults?.dictionary(forKey: Self.dismissedKey) as? [String: Double] ?? [:]
        let cutoff = Date().addingTimeInterval(-30 * 86_400)            // lembra por 30 dias
        dismissed = saved.mapValues { Date(timeIntervalSince1970: $0) }.filter { $0.value > cutoff }
        provider.start { [weak self] in self?.apply($0) }
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.prune(); self?.dismissIdle(); self?.clock = .now }     // o relógio faz o uso "vencer" mesmo sem eventos
        }
    }

    // MARK: Derivados (fonte única da verdade: `sessions` + `usage`)

    /// Fila de aprovação: um pedido por vez, o mais antigo primeiro.
    var pending: [AgentSession] {
        sessions.filter { $0.status == .waitingApproval }
            .sorted { ($0.askedAt ?? .distantFuture) < ($1.askedAt ?? .distantFuture) }
    }

    /// A fase mais ativa entre as sessões que estão trabalhando: rodando ferramenta > pensando > parado.
    /// Sessão "trabalhando" sem nenhum evento há 10 min (ex.: você interrompeu com Esc, e o Claude não avisa) não conta.
    var activity: AgentPhase {
        sessions.filter { $0.status == .working && clock.timeIntervalSince($0.updatedAt) < Self.activityLifetime }
            .map(\.phase).max() ?? .idle
    }

    /// A estrela de resumo da pílula (fechada e cabeçalho): o estado da sessão mais urgente, com o mesmo desenho dos cards e das linhas.
    /// Pedido esperando você > erro > trabalhando (a fase mais ativa) > concluída que você ainda não viu > parada.
    var aggregateStar: ClaudeTerminalState {
        if sessions.contains(where: { $0.status == .waitingApproval }) { return .waiting }
        if sessions.contains(where: { $0.status == .error }) { return .error }
        if sessions.contains(where: { $0.status == .working }) { return .working(activity) }
        if sessions.contains(where: \.isUnseenDone) { return .done }
        return .idle
    }

    /// Fase de uma sessão para a lista: a dela se está trabalhando e recente; senão, parada.
    func livePhase(_ s: AgentSession) -> AgentPhase {
        s.status == .working && clock.timeIntervalSince(s.updatedAt) < Self.activityLifetime ? s.phase : .idle
    }

    var unseenCount: Int { sessions.filter(\.isUnseenDone).count }

    /// Lista por urgência (pedido e erro primeiro) e, no resto, pela última interação (mais recente em cima). O destaque de "não vista" NÃO muda a posição:
    /// uma linha que muda de lugar quando você passa o mouse faz você clicar na linha errada.
    var ordered: [AgentSession] {
        sessions.sorted {
            let (a, b) = (Self.rank($0), Self.rank($1))
            return a != b ? a < b : $0.lastInteraction > $1.lastInteraction
        }
    }

    /// Só na pílula fechada: pedido pendente (laranja, fica até você responder) ou tarefa que acabou de concluir
    /// (verde, por alguns segundos). Aberta, você já está olhando para ela.
    var borderAlert: BorderAlert? {
        switch mode {
        case .mini: return .attention
        case .extended: return doneFlash ? .done : nil
        default: return nil
        }
    }

    /// Modo "só Spotify" com música tocando: a pílula existe mesmo sem sessões do Claude. Quem liga é o MusicStore (via main).
    @Published var musicPill = false
    /// Há um aviso de outro módulo (CI) para mostrar na asa: a pílula existe mesmo sem sessões do Claude.
    @Published var externalAlertPill = false
    /// O aviso de CI mostrado como cartão (com Abrir e Dispensar) na pílula fechada, por `ciCardSeconds`. Depois fica só a asa e a aba.
    @Published private(set) var ciCard: Alert?
    private var ciCardUntil: Date?
    static let ciCardSeconds: TimeInterval = 30
    func showCICard(_ alert: Alert, for seconds: TimeInterval = SessionStore.ciCardSeconds, now: Date = .now) { ciCard = alert; ciCardUntil = now.addingTimeInterval(seconds) }
    func hideCICard() { ciCard = nil; ciCardUntil = nil }
    /// Passar o mouse na pílula abre a lista? Não, enquanto o cartão de CI está à vista: ele tem botões (Abrir e Dispensar) e a lista os esconderia
    /// antes do clique. Pedidos de aprovação seguem abrindo a lista (ela mostra os botões deles).
    var hoverExpands: Bool { !(mode == .mini && pending.isEmpty && activeCICard != nil) }
    var activeCICard: Alert? { guard let a = ciCard, let u = ciCardUntil, clock < u else { return nil }; return a }
    /// Há algo para mostrar na pílula (sessões ou música)?
    var hasContent: Bool { !sessions.isEmpty || musicPill || externalAlertPill }
    /// Há um módulo com tela própria ligado (Notas): a pílula abre ao passar o mouse no notch mesmo sem sessões nem música.
    /// Fechada e sem nada para mostrar, continua escondida.
    @Published var hasTabModules = false
    var isReachable: Bool { hasContent || hasTabModules }

    var mode: PillMode {
        if !hasContent && !(hasTabModules && isExpanded) { return .hidden }
        if isExpanded { return openedID.flatMap { id in sessions.first { $0.id == id } } != nil || historyReading != nil ? .conversation : .expanded }
        if sessions.allSatisfy(\.idleHidden), !musicPill, !externalAlertPill { return .hidden }     // só há sessões paradas: pílula some, o mouse no notch as mostra
        return pending.isEmpty ? (activeCICard != nil ? .mini : .extended) : .mini
    }

    /// Sessões que contam na pílula fechada (as recolhidas por inatividade só aparecem na lista aberta).
    var activeCount: Int { sessions.filter { !$0.idleHidden }.count }

    private static func rank(_ s: AgentSession) -> Int {
        switch s.status {
        case .waitingApproval: return 0
        case .error: return 1
        case .working, .done: return 2          // trabalhando e concluída se misturam, pela última interação
        }
    }

    // MARK: Ações

    /// Onde ficam as regras de "sempre permitir" e a auditoria. Nulos nos testes (não escrevem em ~/.filchr); o app os liga ao abrir.
    var ruleStore: ApprovalRuleStore?
    var audit: ApprovalAudit?
    /// Avisa a tela de Ajustes (lista de regras) que algo mudou.
    @Published private(set) var rulesRevision = 0

    func decide(_ id: String, approve: Bool, via: ApprovalAudit.Via = .list) {
        provider.respond(sessionID: id, approve: approve)
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        audit?.append(.init(at: .now, project: sessions[i].project, tool: sessions[i].toolName, detail: sessions[i].command,
                            decision: approve ? .approved : .denied, via: via, rule: nil))
        sessions[i].status = .working
        sessions[i].phase = approve ? .tool : .thinking       // aprovado: a ferramenta vai rodar; negado: o modelo segue
        sessions[i].askedAt = nil
        sessions[i].toolName = ""
        sessions[i].command = ""
        sessions[i].preview = nil
        sessions[i].message = approve ? "Aprovado, continuando…" : "Negado por você"
    }

    /// A regra que "Sempre" criaria para este pedido (nil = perigoso, composto, fora de pasta…). O comando da sessão vem abreviado (`~`, 400 caracteres).
    func suggestedRule(for s: AgentSession) -> ApprovalRule? {
        guard s.status == .waitingApproval, !s.manual, !s.command.hasSuffix("…") else { return nil }
        let input = s.command.hasPrefix("~/") ? NSHomeDirectory() + s.command.dropFirst() : s.command
        return ApprovalPolicy.suggest(tool: s.toolName, input: input, cwd: s.cwd)
    }

    /// Aprova este pedido e cria a regra: os próximos iguais, neste projeto, passam sem perguntar até ela vencer.
    func alwaysAllow(_ id: String, via: ApprovalAudit.Via = .list) {
        guard let s = sessions.first(where: { $0.id == id }), let rule = suggestedRule(for: s), let ruleStore else { return }
        ruleStore.add(rule)
        rulesRevision += 1
        decide(id, approve: true, via: via)
    }

    func revokeRule(_ id: String) { ruleStore?.remove(id: id); rulesRevision += 1 }
    func bumpRules() { rulesRevision += 1 }

    /// Abre a conversa de uma sessão (clique na linha). `back` volta à lista; `collapse` fecha tudo.
    /// Quem pode tratar o clique numa sessão antes da conversa abrir (a tela cheia leva ao terminal dela). true = já tratou.
    var openInterceptor: ((String) -> Bool)?
    func open(_ id: String) {
        if openInterceptor?(id) == true { markSeen(id); return }
        if openedID != id { pastedImages = [] }; openedID = id; isExpanded = true; markSeen(id)
    }
    func back() { openedID = nil; lastOpenedID = nil; historyReading = nil; pastedImages = [] }
    /// Abre uma conversa antiga em leitura. Não vira sessão: a lista de agentes continua só com o que está vivo.
    func openHistory(_ c: ConversationSummary) { historyReading = c; openedID = nil; isExpanded = true; pastedImages = [] }

    /// Acrescenta uma imagem à mensagem. Passou do limite: não anexa e avisa (o arquivo já salvo é apagado).
    @discardableResult
    func attachImage(_ image: PastedImage) -> Bool {
        guard pastedImages.count < Self.maxImages else {
            try? FileManager.default.removeItem(atPath: image.path)
            showNotice("no máximo \(Self.maxImages) imagens por mensagem")
            return false
        }
        pastedImages.append(image)
        return true
    }

    func removeImage(_ path: String) { pastedImages.removeAll { $0.path == path } }
    func clearImages() { pastedImages = [] }

    private func showNotice(_ text: String) {
        attachNotice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { self?.attachNotice = nil }
        }
    }
    /// "Digitando" só vale quando o campo tem foco E a janela realmente recebeu o teclado.
    /// (O SwiftUI pode focar o campo sozinho ao abrir; sem o teclado da janela isso não conta.)
    /// Você viu a conclusão desta sessão (abriu, passou o mouse ou marcou): o destaque some.
    func markSeen(_ id: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), sessions[i].unseen else { return }
        sessions[i].unseen = false
    }

    func markAllSeen() {
        for i in sessions.indices where sessions[i].unseen { sessions[i].unseen = false }
    }

    /// Tira uma sessão da lista do notch (o Claude continua aberto). Não vale para quem espera sua resposta.
    func dismiss(_ id: String) {
        guard let s = sessions.first(where: { $0.id == id }), s.status != .waitingApproval else { return }
        sessions.removeAll { $0.id == id }
        dismissed[id] = .now
        if openedID == id { openedID = nil }
        saveDismissed()
    }

    /// Remove de uma vez todas as sessões concluídas.
    func dismissFinished() {
        for s in sessions where s.status == .done { dismiss(s.id) }
    }

    var hasFinished: Bool { sessions.contains { $0.status == .done } }

    private func saveDismissed() {
        defaults?.set(dismissed.mapValues { $0.timeIntervalSince1970 }, forKey: Self.dismissedKey)
    }

    func setFieldFocused(_ on: Bool) { fieldFocused = on; refreshTyping() }
    func setPanelKey(_ on: Bool) { panelKey = on; refreshTyping() }
    private func refreshTyping() { isTyping = fieldFocused && panelKey }
    func collapse() {
        if isPinned || keepOpen { return }
        lastOpenedID = openedID                              // lembra para reabrir; voltar à lista (back) o esquece
        isExpanded = false; openedID = nil; historyReading = nil; pastedImages = []
    }

    // MARK: Prévia (janela de ajustes)

    private var usageBeforePreview: UsageInfo??

    /// Mostra na pílula real um estado com dados de exemplo, sem tocar (nem alertar) as sessões de verdade.
    func startPreview(_ target: PreviewTarget) {
        suppressAlerts = true
        defer { suppressAlerts = false }
        if usageBeforePreview == nil { usageBeforePreview = .some(usage) }
        for s in DemoData.sessions(pendingApproval: target != .extended, transcript: DemoData.transcriptPath()) { apply(.upsert(s)) }
        usage = UsageInfo(fiveHour: 0.62, fiveHourResetsAt: .now.addingTimeInterval(8280))
        isPinned = true
        switch target {
        case .extended, .mini: openedID = nil; isExpanded = false
        case .list: openedID = nil; isExpanded = true
        case .conversation: open(DemoData.prefix + "1")
        }
    }

    func stopPreview() {
        guard isPinned else { return }
        sessions.removeAll { $0.id.hasPrefix(DemoData.prefix) }
        if let saved = usageBeforePreview { usage = saved }
        usageBeforePreview = nil
        isPinned = false
        isExpanded = false; openedID = nil
    }

    /// Injetável nos testes. Padrão: o processo existe e ainda é o Claude.
    var isProcessAlive: (Int32) -> Bool = { ProcessProbe.isClaudeAlive($0) }

    /// Com o pid do Claude conhecido, a sessão fica enquanto o processo viver (mesmo parada esperando o próximo
    /// prompt) e sai quando ele fecha. Sem pid (eventos antigos), vale o prazo por inatividade.
    func prune(now: Date = .now) {
        for i in sessions.indices where sessions[i].unseen && now.timeIntervalSince(sessions[i].updatedAt) > Self.unseenLifetime {
            sessions[i].unseen = false                                     // ninguém olhou em 10 min: deixa de destacar
        }
        sessions.removeAll { s in
            if s.pid > 0 { return !isProcessAlive(s.pid) }
            let age = now.timeIntervalSince(s.updatedAt)
            return (s.status == .done || s.status == .error) ? age > Self.doneLifetime : age > Self.staleLifetime
        }
    }

    /// Sessão concluída, já vista e parada há `after`, com a pílula recolhida: sai da pílula fechada.
    /// Só `done` expira: pedido pendente, erro e trabalhando nunca (trabalhando sem sinal pode ser um build longo).
    nonisolated static func isIdleDone(_ s: AgentSession, now: Date, collapsedSince: Date?, after: TimeInterval) -> Bool {
        guard s.status == .done, !s.unseen, !s.idleHidden, let c = collapsedSince else { return false }
        return now.timeIntervalSince(max(s.updatedAt, c)) >= after
    }

    /// Não apaga: a sessão continua na lista (aparece ao passar o mouse no notch) e volta à pílula com atividade nova.
    func dismissIdle(now: Date = .now) {
        guard let after = idleHideAfter(), !isPinned, !isTyping, openedID == nil else { return }
        for i in sessions.indices where Self.isIdleDone(sessions[i], now: now, collapsedSince: collapsedSince, after: after) {
            sessions[i].idleHidden = true
        }
    }

    // MARK: Eventos

    func apply(_ event: SessionEvent) {
        switch event {
        case .upsert(var s):
            if let at = dismissed[s.id] {
                if s.updatedAt <= at { return }                 // evento antigo (ex.: reconstruído ao abrir o app): continua removida
                dismissed[s.id] = nil; saveDismissed()          // atividade nova: a sessão volta
            }
            let old = sessions.first { $0.id == s.id }
            if let old { s.startedAt = old.startedAt }
            s.interactionAt = Self.interaction(old: old, new: s)
            // Não vista: acabou de passar de "trabalhando" para "concluída" sem a conversa aberta. Nova atividade limpa.
            let watching = mode == .conversation && openedID == s.id
            switch (old?.status, s.status) {
            case (.working?, .done): s.unseen = !watching
            case (_, .done): s.unseen = old?.unseen ?? false          // outro Stop da mesma sessão: mantém como estava
            default: s.unseen = false
            }
            Self.carryTodo(from: old, into: &s)
            s.askedAt = s.status == .waitingApproval ? (old?.status == .waitingApproval ? old?.askedAt : .now) : nil
            if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.append(s) }
            detectTransition(old: old, new: s)
        case .remove(let id):
            sessions.removeAll { $0.id == id }
            if openedID == id { openedID = nil }
        case .usage(let u):
            usage = u
            if u.fiveHour >= Self.tokenThreshold, !tokensAlerted {
                tokensAlerted = true
                alert(.tokens)
            } else if u.fiveHour < Self.tokenThreshold - 0.05 { tokensAlerted = false }
        }
    }

    /// A última interação: muda quando o estado vira (começou um turno, terminou, pediu ou recebeu resposta); os eventos de ferramenta no meio
    /// do turno só repetem o "trabalhando" e não mexem nela. Assim a lista não embaralha enquanto várias sessões trabalham.
    static func interaction(old: AgentSession?, new s: AgentSession) -> Date {
        guard let old else { return s.updatedAt }
        return old.status != s.status ? s.updatedAt : old.lastInteraction
    }

    /// A lista de tarefas só chega no evento do TodoWrite; os outros eventos a herdam. Uma lista concluída some quando começa o turno seguinte.
    static func carryTodo(from old: AgentSession?, into s: inout AgentSession) {
        guard s.todo == nil, let t = old?.todo else { return }
        if t.isComplete, old?.status == .done, s.status == .working { return }
        s.todo = t
    }

    private func detectTransition(old: AgentSession?, new s: AgentSession) {
        switch (old?.status, s.status) {
        case (let o, .waitingApproval) where o != .waitingApproval:
            alert(.approval)
        case (.working?, .done):
            alert(.done)
            flashDone()
        case (let o, .error) where o != .error:
            alert(.error)
        default: break
        }
    }

    private func flashDone() {
        doneFlash = true
        doneFlashCount += 1
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.doneFlash = false }
        }
    }
}

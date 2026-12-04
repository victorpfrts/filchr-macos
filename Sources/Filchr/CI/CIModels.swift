import Foundation

/// O que o módulo de repositórios e CI mostra, independente do provedor (Azure DevOps agora, GitHub depois).
/// Tudo aqui é só leitura: o Filchr não vota, não aprova, não completa PR e não dispara pipeline.
enum CIProviderKind: String, Equatable { case azure, github
    var title: String { self == .azure ? "Azure DevOps" : "GitHub" }
}

/// Os votos do Azure: 10 aprovado, 5 aprovado com sugestões, 0 sem voto, -5 aguardando o autor, -10 rejeitado.
struct ReviewVotes: Equatable {
    var approved = 0, waitingForAuthor = 0, rejected = 0, noVote = 0
    var total: Int { approved + waitingForAuthor + rejected + noVote }

    mutating func add(_ vote: Int) {
        switch vote {
        case 5...: approved += 1
        case -5: waitingForAuthor += 1
        case ..<(-5): rejected += 1
        default: noVote += 1
        }
    }
}

/// Um revisor de um PR, com o voto dele.
struct Reviewer: Equatable {
    let name: String
    let vote: Int
    let isMe: Bool
    let isRequired: Bool
    var label: String {
        switch vote { case 5...: return "aprovou"; case -5: return "aguarda o autor"; case ..<(-5): return "rejeitou"; default: return "sem voto" }
    }
}

/// Uma verificação do PR (validação de build ou status externo): é o que o Azure mostra como "checks" na tela do PR.
struct PolicyCheck: Equatable {
    enum Status: Equatable { case approved, rejected, queued, running, broken, notApplicable }
    let name: String
    let status: Status
    let isBlocking: Bool
    let isExpired: Bool           // o resultado ficou velho (o alvo ou o código mudou): precisa reenfileirar
}

/// O resumo das verificações que BLOQUEIAM o PR. Falhou ou expirou impede o merge, mesmo com aprovação.
enum ChecksState: Equatable { case none, passed, pending, expired, failed }

struct PullRequestSummary: Identifiable, Equatable {
    let provider: CIProviderKind
    let id: String                  // estável entre consultas: "azure:org/projeto/123"
    let number: Int
    var repoID = ""                 // identificador do repositório (para consultas por PR)
    var authorIsMe = false
    var isOpen = true               // ativo (não concluído nem abandonado)
    let title: String
    let repo: String
    let project: String
    let sourceBranch: String        // sem o prefixo refs/heads/
    let targetBranch: String
    let author: String
    let isDraft: Bool
    let createdAt: Date
    let url: URL?
    var myVote: Int?                // nil = não sou revisor deste PR
    var iAmRequired = false
    var votes = ReviewVotes()
    var reviewers: [Reviewer] = []
    var projectID = ""
    var checks: [PolicyCheck] = []   // só dos meus PRs (uma consulta por PR)
    var hasMergeConflicts = false
    var lastActivityAt: Date?       // a última alteração em qualquer conversa do PR (inclui as de sistema: push, voto); só lido para os meus PRs
    /// Quando algo aconteceu por último no PR: a atividade, ou a criação se nada mais aconteceu. É a ordem da lista dos meus PRs.
    var activityAt: Date { max(createdAt, lastActivityAt ?? createdAt) }
    var openComments = 0            // conversas abertas de outras pessoas (só lido para os meus PRs)

    var checksState: ChecksState {
        let blocking = checks.filter { $0.isBlocking && $0.status != .notApplicable }
        guard !blocking.isEmpty else { return .none }
        if blocking.contains(where: { $0.status == .rejected || $0.status == .broken }) { return .failed }
        if blocking.contains(where: { $0.isExpired && $0.status != .approved }) { return .expired }
        if blocking.contains(where: { $0.status == .queued || $0.status == .running }) { return .pending }
        return .passed
    }
    /// A primeira verificação que impede o merge (para dizer qual é).
    var blockingCheck: PolicyCheck? {
        checks.first { $0.isBlocking && ($0.status == .rejected || $0.status == .broken) } ?? checks.first { $0.isBlocking && $0.isExpired && $0.status != .approved }
    }

    /// Estou na lista de revisores e ainda não votei (e não é rascunho): é o que a fila de revisão mostra.
    var waitsForMyReview: Bool { myVote == 0 && !isDraft }
}

enum PipelineState: Equatable {
    case queued, running, succeeded, partial, failed, canceled
    var isFinished: Bool { self != .queued && self != .running }
    var label: String {
        switch self {
        case .queued: return "na fila"
        case .running: return "em andamento"
        case .succeeded: return "ok"
        case .partial: return "ok com avisos"
        case .failed: return "falhou"
        case .canceled: return "cancelado"
        }
    }
}

struct PipelineRunSummary: Identifiable, Equatable {
    let provider: CIProviderKind
    let id: String
    let number: String              // número da execução, como o provedor mostra
    let definition: String          // nome do pipeline
    let repo: String
    let project: String
    let branch: String              // "main" ou "PR #123" (build de PR)
    let pullRequestNumber: Int?
    let state: PipelineState
    let queuedAt: Date
    let finishedAt: Date?
    let requestedBy: String
    let requestedById: String
    let url: URL?

    /// "#12147": o número da execução no Azure. O texto do `buildNumber` costuma ser o modelo de nome do pipeline
    /// ("12147 [0.1.0.2026 at 16h12m]"), longo demais para uma linha.
    var shortLabel: String {
        if let last = id.split(separator: "/").last, Int(last) != nil { return "#\(last)" }
        let digits = number.prefix { $0.isNumber }
        return digits.isEmpty ? String(number.prefix(12)) : "#\(digits)"
    }
}

/// Uma aprovação de ambiente de pipeline esperando alguém (só leitura: o Filchr nunca aprova).
struct PendingApproval: Identifiable, Equatable {
    let id: String
    let pipeline: String
    let project: String
    let url: URL?
    let createdAt: Date
}

/// Um item do Azure Boards (tarefa, bug, spike...) e os PRs ligados a ele.
struct WorkItemSummary: Identifiable, Equatable {
    let id: String                  // "azure:org/projeto/wi/4602"
    let number: Int
    let title: String
    let type: String
    let state: String
    let project: String
    let assignedTo: String?
    let assignedToMe: Bool
    let stateChangedAt: Date
    let url: URL?
    var updatedAt: Date? = nil                   // a última mudança de qualquer campo (System.ChangedDate); nil nos itens antigos
    var summary = ""                             // a descrição do item em texto simples (o Azure manda HTML), cortada
    var linkedPRs: [PullRequestSummary] = []     // só os PRs ainda abertos
    var linkedPRCount = 0                        // todos os ligados, abertos ou não
    var latestBuilds: [String: PipelineRunSummary] = [:]   // PR id → execução mais recente (só dos PRs que eu reviso)

    /// Algum PR aberto do item espera o meu voto.
    var needsMyReview: Bool { linkedPRs.contains { $0.waitsForMyReview } }
    func daysInState(now: Date) -> Int { max(0, Int(now.timeIntervalSince(stateChangedAt) / 86_400)) }
}

/// O que o board mostra: os itens no meu nome e os que estão na coluna de revisão.
struct BoardSnapshot: Equatable {
    var myItems: [WorkItemSummary] = []          // atribuídos a mim, não concluídos, em qualquer coluna
    var reviewItems: [WorkItemSummary] = []      // no estado de revisão (Code Review), de qualquer pessoa
    var teamItems: [WorkItemSummary] = []        // nas etapas escolhidas para "Todos" (inclui a de revisão), de qualquer pessoa
    var flows: [String: [WorkflowState]] = [:]   // "projeto|tipo" → os estados do tipo na ordem do Azure (a descoberta das etapas)
    var flowsFetchedAt: Date = .distantPast
    var typeColors: [String: String] = [:]       // "projeto|tipo" → a cor do tipo no Azure ("CC293D"), lida junto com as etapas
    var fetchedAt: Date = .distantPast

    /// As etapas que fazem sentido escolher para "Todos": as de andamento de algum tipo, na ordem do fluxo, mais as já escolhidas (mesmo que o Azure não as liste).
    func stageChoices(order: [String], chosen: [String]) -> [String] {
        let inProgress = Set(flows.values.flatMap { $0 }.filter { $0.category == .inProgress }.map { $0.name.lowercased() })
        var seen = Set<String>()
        let fromFlow = order.filter { inProgress.contains($0.lowercased()) }
        return (fromFlow + chosen).filter { seen.insert($0.lowercased()).inserted }
    }

    static func flowKey(project: String, type: String) -> String { "\(project)|\(type)" }

    /// A linha do fluxo do board: o que o Azure descreveu (na ordem das chaves, para não depender do dicionário) com o ajuste manual na frente.
    /// Se a descoberta falhou por inteiro, vale a ordem em que os estados aparecem nos itens.
    func stageOrder(manual: [String]) -> [String] {
        let described = flows.keys.sorted().compactMap { flows[$0] }
        if !described.isEmpty { return BoardStages.order(types: described, manual: manual) }
        var seen = Set<String>(), observed: [WorkflowState] = []
        for item in myItems + teamItems where seen.insert(item.state.lowercased()).inserted { observed.append(WorkflowState(name: item.state, category: .inProgress)) }
        return BoardStages.order(types: [observed], manual: manual)
    }
}

/// O retrato de uma consulta: o que mostrar nas abas e nos selos.
struct CISnapshot: Equatable {
    var myPullRequests: [PullRequestSummary] = []
    var reviewRequests: [PullRequestSummary] = []     // onde sou revisor (todos; a tela decide quantos mostrar)
    var myRuns: [PipelineRunSummary] = []             // execuções recentes pedidas por mim, mais novas primeiro
    var pendingApprovals: [PendingApproval] = []      // aprovações de ambiente esperando por mim
    var board: BoardSnapshot?                         // lido com menos frequência (cache de alguns minutos)
    var fetchedAt: Date = .distantPast

    var reviewsWaitingForMe: [PullRequestSummary] { reviewRequests.filter(\.waitsForMyReview) }
}

enum CIError: Error, Equatable {
    case notConfigured                 // sem organização escolhida
    case signedOut(String)             // sem login no `az` (ou token recusado)
    case network(String)
    case http(Int)

    var message: String {
        switch self {
        case .notConfigured: return "Escolha a organização do Azure DevOps nos Ajustes."
        case .signedOut: return "Sem login no Azure DevOps. Rode `az login` no terminal."
        case .network: return "Sem conexão com o Azure DevOps."
        case .http(let c): return c == 401 || c == 403 ? "O Azure DevOps recusou o acesso (\(c)). Rode `az login` de novo." : "O Azure DevOps respondeu com erro \(c)."
        }
    }
}

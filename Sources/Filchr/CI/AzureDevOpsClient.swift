import Foundation

/// O token de acesso do Azure DevOps. Hoje vem do `az` (que já está logado); nada é gravado no disco.
protocol AccessTokenProviding {
    func token() async throws -> String
}

/// Executa um comando e devolve a saída. Separado para os testes não chamarem o `az` de verdade.
protocol CommandRunning {
    func run(_ command: String, timeout: TimeInterval) async throws -> String
}

struct ShellRunner: CommandRunning {
    /// Um shell de login, para achar o `az` pelo PATH do seu terminal (um app aberto pelo Finder tem PATH mínimo).
    func run(_ command: String, timeout: TimeInterval = 20) async throws -> String {
        try await Task.detached {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-l", "-c", command]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            try p.run()
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit(); killer.cancel()
            guard p.terminationStatus == 0 else { throw CIError.signedOut("az saiu com \(p.terminationStatus)") }
            return String(data: data, encoding: .utf8) ?? ""
        }.value
    }
}

/// Pede o token ao `az account get-access-token` e o guarda em memória até perto de vencer (dura cerca de 1 h).
actor AzCliTokenProvider: AccessTokenProviding {
    static let azureDevOpsResource = "499b84ac-1321-427f-aa17-267ca6975798"      // o identificador fixo do Azure DevOps na Microsoft
    private let runner: CommandRunning
    private let now: () -> Date
    private let margin: TimeInterval
    private var cached: (token: String, expires: Date)?

    init(runner: CommandRunning = ShellRunner(), now: @escaping () -> Date = Date.init, margin: TimeInterval = 300) {
        self.runner = runner; self.now = now; self.margin = margin
    }

    func token() async throws -> String {
        if let c = cached, c.expires.timeIntervalSince(now()) > margin { return c.token }
        let out = try await runner.run("az account get-access-token --resource \(Self.azureDevOpsResource) --query '{t:accessToken,e:expiresOn}' -o json", timeout: 20)
        guard let o = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any], let t = o["t"] as? String, !t.isEmpty
        else { throw CIError.signedOut("resposta do az sem token") }
        cached = (t, Self.expiry(o["e"] as? String) ?? now().addingTimeInterval(1800))
        return t
    }

    func forget() { cached = nil }

    /// "2026-10-03 17:00:40.000000" (hora local) ou ISO 8601.
    static func expiry(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        for fmt in ["yyyy-MM-dd HH:mm:ss.SSSSSS", "yyyy-MM-dd HH:mm:ss"] { f.dateFormat = fmt; if let d = f.date(from: s) { return d } }
        return AzureDevOpsParser.date(s)
    }
}

/// Como o board é lido: o estado que significa "em revisão", os estados que contam como concluídos, as etapas do time e os limites de "parado".
struct BoardSettings: Equatable {
    var reviewState = "Code Review"
    var closedStates = ["Done", "Closed", "Removed", "Invalidado"]
    var resolvedStates = ["Resolvido"]           // só a tela usa: ficam recolhidos
    var stageOrder: [String] = []                // ordem manual das etapas, na frente da descoberta
    var teamStages = ["Em desenvolvimento", "Code Review"]   // etapas que "Todos" traz de qualquer pessoa
    var staleDays = 2, criticalDays = 7          // "parado" e "crítico", em dias na etapa
    init() {}
    init(_ s: LayoutSettings) {
        func list(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        reviewState = s.ciReviewState.trimmingCharacters(in: .whitespaces).isEmpty ? "Code Review" : s.ciReviewState.trimmingCharacters(in: .whitespaces)
        closedStates = list(s.ciClosedStates).isEmpty ? BoardSettings().closedStates : list(s.ciClosedStates)
        resolvedStates = list(s.ciResolvedStates)
        stageOrder = list(s.ciStageOrder)
        teamStages = list(s.ciTodosStages).isEmpty ? BoardSettings().teamStages : list(s.ciTodosStages)
        staleDays = max(1, s.ciStaleDays); criticalDays = max(staleDays, s.ciCriticalDays)
    }
    /// As etapas que a consulta do time busca: as escolhidas mais a de revisão (os avisos dependem dela).
    var queriedStages: [String] {
        var seen = Set<String>()
        return (teamStages + [reviewState]).filter { seen.insert($0.lowercased()).inserted }
    }
}

protocol HTTPFetching {
    func fetch(_ request: URLRequest) async throws -> (data: Data, status: Int)
}

struct URLSessionFetcher: HTTPFetching {
    func fetch(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        do {
            let (data, resp) = try await URLSession.shared.data(for: request)
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { throw CIError.network(error.localizedDescription) }
    }
}

/// Consulta o Azure DevOps (só GET). Uma consulta traz os meus PRs, as revisões em que sou revisor e as execuções recentes minhas.
struct AzureDevOpsClient {
    let org: String
    let tokens: AccessTokenProviding
    var http: HTTPFetching = URLSessionFetcher()
    var now: () -> Date = Date.init
    static let apiVersion = "7.1"
    static let reviewLimit = 100
    static let runsPerProject = 30

    private func get(_ path: String, query: String) async throws -> Data { try await send(path, query: query, body: nil) }

    /// Consulta WIQL: o Azure só a aceita por POST, mas ela apenas LÊ (devolve números de itens). É a única exceção ao "só GET".
    private func wiql(project: String, _ text: String) async throws -> [Int] {
        let seg = project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? project
        let body = try JSONSerialization.data(withJSONObject: ["query": text])
        return try AzureDevOpsParser.wiqlIDs(from: try await send("/\(seg)/_apis/wit/wiql", query: "$top=200&api-version=\(Self.apiVersion)", body: body))
    }

    private func send(_ path: String, query: String, body: Data?) async throws -> Data {
        let base = "https://dev.azure.com/\(org.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? org)"
        guard let url = URL(string: "\(base)\(path)?\(query)") else { throw CIError.network("endereço inválido") }
        var req = URLRequest(url: url); req.httpMethod = body == nil ? "GET" : "POST"; req.timeoutInterval = 30
        if let body { req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        req.setValue("Bearer \(try await tokens.token())", forHTTPHeaderField: "Authorization")
        let (data, status) = try await http.fetch(req)
        guard status == 200 else { throw status == 401 || status == 403 ? CIError.signedOut("HTTP \(status)") : CIError.http(status) }
        return data
    }

    private func openComments(of pr: PullRequestSummary, me: AzureDevOpsParser.Me) async throws -> (open: Int, lastActivity: Date?) {
        func seg(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
        let data = try await get("/\(seg(pr.project))/_apis/git/repositories/\(seg(pr.repo))/pullRequests/\(pr.number)/threads", query: "api-version=\(Self.apiVersion)")
        return (try AzureDevOpsParser.openThreads(from: data, me: me), try? AzureDevOpsParser.lastActivity(from: data))
    }

    /// O board: os itens no meu nome (qualquer estado não concluído) e os das etapas do time (a de revisão sempre), com os PRs ligados.
    /// `known` são os PRs que a consulta principal já trouxe (evita buscar de novo). `previous` é o board anterior: dele vêm os estados
    /// já descobertos de cada tipo de item, que só são lidos de novo depois de `flowsTTL`.
    func board(settings: BoardSettings, me: AzureDevOpsParser.Me, projects: [String], known: [PullRequestSummary], previous: BoardSnapshot? = nil) async throws -> BoardSnapshot {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }
        let closed = settings.closedStates.map(q).joined(separator: ", ")
        let stages = settings.queriedStages.map(q).joined(separator: ", ")
        var parsed: [AzureDevOpsParser.ParsedWorkItem] = []
        var mineIDs = Set<Int>(), stageIDs = Set<Int>()
        for project in projects {
            let mine = try await wiql(project: project, "Select [System.Id] From WorkItems Where [System.AssignedTo] = @Me AND [System.TeamProject] = @project AND [System.State] NOT IN (\(closed)) order by [System.ChangedDate] desc")
            let team = try await wiql(project: project, "Select [System.Id] From WorkItems Where [System.State] IN (\(stages)) AND [System.TeamProject] = @project order by [System.ChangedDate] desc")
            mineIDs.formUnion(mine); stageIDs.formUnion(team)
        }
        let ids = Array(mineIDs.union(stageIDs)).sorted()
        for chunk in stride(from: 0, to: ids.count, by: 100).map({ Array(ids[$0 ..< min($0 + 100, ids.count)]) }) {
            let data = try await get("/_apis/wit/workitems", query: "ids=\(chunk.map(String.init).joined(separator: ","))&$expand=relations&api-version=\(Self.apiVersion)")
            parsed += try AzureDevOpsParser.workItems(from: data, org: org, me: me)
        }
        let (flows, flowsAt) = await workflows(for: parsed.map(\.item), previous: previous)
        // PRs ligados: os que já temos e os que faltam (um por vez, em paralelo).
        let knownByKey = Dictionary(known.map { (AzureDevOpsParser.PRKey(repoID: $0.repoID, number: $0.number), $0) }, uniquingKeysWith: { a, _ in a })
        let wanted = Set(parsed.flatMap(\.prKeys))
        var prs = knownByKey.filter { wanted.contains($0.key) }
        let missing = wanted.filter { prs[$0] == nil }
        await withTaskGroup(of: (AzureDevOpsParser.PRKey, PullRequestSummary?).self) { group in
            for key in missing {
                group.addTask {
                    let data = try? await self.get("/_apis/git/repositories/\(key.repoID)/pullRequests/\(key.number)", query: "api-version=\(Self.apiVersion)")
                    return (key, data.flatMap { try? AzureDevOpsParser.pullRequest(from: $0, org: self.org, me: me) })
                }
            }
            for await (key, pr) in group { if let pr { prs[key] = pr } }
        }
        func summarize(_ p: AzureDevOpsParser.ParsedWorkItem) -> WorkItemSummary {
            var item = p.item
            item.linkedPRCount = p.prKeys.count
            item.linkedPRs = p.prKeys.compactMap { prs[$0] }.filter(\.isOpen).sorted { $0.number < $1.number }
            return item
        }
        var snap = BoardSnapshot()
        let byID = Dictionary(parsed.map { ($0.item.number, summarize($0)) }, uniquingKeysWith: { a, _ in a })
        func named(_ state: String, in list: [String]) -> Bool { list.contains { $0.caseInsensitiveCompare(state) == .orderedSame } }
        snap.myItems = mineIDs.compactMap { byID[$0] }.sorted { $0.stateChangedAt > $1.stateChangedAt }
        snap.teamItems = stageIDs.compactMap { byID[$0] }.filter { named($0.state, in: settings.queriedStages) }.sorted { $0.stateChangedAt > $1.stateChangedAt }
        snap.flows = flows; snap.flowsFetchedAt = flowsAt
        snap.typeColors = await typeColors(projects: Set(parsed.map(\.item.project)), previous: previous)
        var review = snap.teamItems.filter { named($0.state, in: [settings.reviewState]) }
        // O build mais recente de cada PR que eu preciso revisar (para saber se vale abrir).
        let toCheck = review.flatMap(\.linkedPRs).filter(\.waitsForMyReview)
        var builds: [String: PipelineRunSummary] = [:]
        await withTaskGroup(of: (String, PipelineRunSummary?).self) { group in
            for pr in toCheck {
                group.addTask {
                    let seg = pr.project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? pr.project
                    let data = try? await self.get("/\(seg)/_apis/build/builds", query: "branchName=refs/pull/\(pr.number)/merge&repositoryId=\(pr.repoID)&repositoryType=TfsGit&$top=1&queryOrder=queueTimeDescending&api-version=\(Self.apiVersion)")
                    return (pr.id, data.flatMap { try? AzureDevOpsParser.runs(from: $0, org: self.org).first })
                }
            }
            for await (id, run) in group { if let run { builds[id] = run } }
        }
        for i in review.indices { review[i].latestBuilds = builds.filter { b in review[i].linkedPRs.contains { $0.id == b.key } } }
        snap.reviewItems = review
        snap.fetchedAt = Date()
        return snap
    }

    static let flowsTTL: TimeInterval = 6 * 3600

    /// Os estados de cada (projeto, tipo) dos itens lidos. Reaproveita os do board anterior enquanto forem recentes; busca só os que faltam,
    /// em paralelo. Falha de um tipo não derruba o board: ele fica sem a ordem própria e cai em "Outros".
    private func workflows(for items: [WorkItemSummary], previous: BoardSnapshot?) async -> ([String: [WorkflowState]], Date) {
        let fresh = previous.map { now().timeIntervalSince($0.flowsFetchedAt) < Self.flowsTTL } ?? false
        var flows = fresh ? previous?.flows ?? [:] : [:]
        let wanted = Set(items.filter { !$0.type.isEmpty }.map { BoardSnapshot.flowKey(project: $0.project, type: $0.type) })
        let missing = wanted.filter { flows[$0] == nil }
        await withTaskGroup(of: (String, [WorkflowState]?).self) { group in
            for key in missing {
                let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                group.addTask {
                    func seg(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
                    let data = try? await self.get("/\(seg(parts[0]))/_apis/wit/workitemtypes/\(seg(parts[1]))/states", query: "api-version=\(Self.apiVersion)")
                    return (key, data.flatMap { try? AzureDevOpsParser.workflowStates(from: $0) })
                }
            }
            for await (key, list) in group { if let list, !list.isEmpty { flows[key] = list } }
        }
        let at = (fresh && missing.isEmpty ? previous?.flowsFetchedAt : nil) ?? now()
        return (flows, flows.isEmpty ? .distantPast : at)
    }

    /// A cor de cada tipo de item, por projeto (uma consulta por projeto). Reaproveita as do board anterior enquanto as etapas forem recentes.
    private func typeColors(projects: Set<String>, previous: BoardSnapshot?) async -> [String: String] {
        let fresh = previous.map { now().timeIntervalSince($0.flowsFetchedAt) < Self.flowsTTL } ?? false
        var colors = fresh ? previous?.typeColors ?? [:] : [:]
        let missing = projects.filter { p in !p.isEmpty && !colors.keys.contains { $0.hasPrefix(p + "|") } }
        await withTaskGroup(of: (String, [String: String]?).self) { group in
            for project in missing {
                group.addTask {
                    let seg = project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? project
                    let data = try? await self.get("/\(seg)/_apis/wit/workitemtypes", query: "api-version=\(Self.apiVersion)")
                    return (project, data.flatMap { try? AzureDevOpsParser.workItemTypeColors(from: $0) })
                }
            }
            for await (project, list) in group { for (type, color) in list ?? [:] { colors[BoardSnapshot.flowKey(project: project, type: type)] = color } }
        }
        return colors
    }

    private func checks(of pr: PullRequestSummary) async throws -> [PolicyCheck] {
        guard !pr.projectID.isEmpty else { return [] }
        let artifact = "vstfs:///CodeReview/CodeReviewId/\(pr.projectID)/\(pr.number)"
        let data = try await get("/\(pr.projectID)/_apis/policy/evaluations", query: "artifactId=\(artifact)&api-version=7.1-preview.1")
        return try AzureDevOpsParser.checks(from: data)
    }

    func snapshot(board loader: BoardLoader? = nil, boardSettings: BoardSettings = BoardSettings(), forceBoard: Bool = false) async throws -> CISnapshot {
        let me = try AzureDevOpsParser.me(from: try await get("/_apis/connectionData", query: "api-version=7.1-preview"))
        let v = Self.apiVersion
        async let mine = get("/_apis/git/pullrequests", query: "searchCriteria.status=active&searchCriteria.creatorId=\(me.id)&$top=50&api-version=\(v)")
        async let reviews = get("/_apis/git/pullrequests", query: "searchCriteria.status=active&searchCriteria.reviewerId=\(me.id)&$top=\(Self.reviewLimit)&api-version=\(v)")
        let projects = try AzureDevOpsParser.projects(from: try await get("/_apis/projects", query: "$top=100&api-version=\(v)"))
        var runs: [PipelineRunSummary] = []
        var approvals: [PendingApproval] = []
        for project in projects {
            let seg = project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? project
            let data = try await get("/\(seg)/_apis/build/builds", query: "requestedFor=\(me.id)&$top=\(Self.runsPerProject)&queryOrder=queueTimeDescending&api-version=\(v)")
            runs += try AzureDevOpsParser.runs(from: data, org: org).filter { $0.requestedById == me.id }
            // As aprovações são um extra: se a consulta falhar (permissão, formato), o resto continua valendo.
            if let a = try? await get("/\(seg)/_apis/pipelines/approvals", query: "state=pending&api-version=7.1-preview.1") {
                let mine = (try? AzureDevOpsParser.approvals(from: a, org: org, project: project, me: me)) ?? []
                approvals += mine
                if let shape = AzureDevOpsParser.approvalShape(from: a) { AppLog.shared.info("aprovações de \(project): \(shape); minhas: \(mine.count)") }
            }
        }
        var snap = CISnapshot()
        var myPRs = try AzureDevOpsParser.pullRequests(from: try await mine, org: org, me: me).sorted { $0.createdAt > $1.createdAt }
        await withTaskGroup(of: (Int, Int, Date?, [PolicyCheck]).self) { group in         // conversas, última atividade e verificações de cada PR meu, em paralelo (falha = vazio)
            for (i, pr) in myPRs.enumerated() {
                group.addTask {
                    let c = try? await self.openComments(of: pr, me: me)
                    return (i, c?.open ?? 0, c?.lastActivity, (try? await self.checks(of: pr)) ?? [])
                }
            }
            for await (i, n, last, checks) in group { myPRs[i].openComments = n; myPRs[i].lastActivityAt = last; myPRs[i].checks = checks }
        }
        myPRs.sort { $0.activityAt > $1.activityAt }                      // a lista dos meus PRs: quem mexeu por último primeiro
        snap.myPullRequests = myPRs
        snap.pendingApprovals = approvals
        snap.reviewRequests = try AzureDevOpsParser.pullRequests(from: try await reviews, org: org, me: me).sorted { $0.createdAt > $1.createdAt }
        snap.myRuns = runs.sorted { $0.queuedAt > $1.queuedAt }
        snap.fetchedAt = now()
        if let loader {                                       // o board muda devagar: cache de alguns minutos; se falhar, vale o último
            let known = snap.myPullRequests + snap.reviewRequests
            let before = await loader.lastBoard
            snap.board = await loader.load(force: forceBoard, settings: boardSettings) { [self] in
                try await board(settings: boardSettings, me: me, projects: projects, known: known, previous: before)
            }
        }
        return snap
    }
}

/// Guarda o último board lido e só consulta de novo depois de `ttl` (ou se os Ajustes do board mudaram, ou à força).
actor BoardLoader {
    private var cached: BoardSnapshot?
    private var settings: BoardSettings?
    var lastBoard: BoardSnapshot? { cached }              // o último board bom (dele vêm os estados já descobertos)
    private let ttl: TimeInterval
    private let now: () -> Date
    // ttl abaixo do intervalo mais curto (15 s): cada leitura traz o board novo
    init(ttl: TimeInterval = 12, now: @escaping () -> Date = Date.init) { self.ttl = ttl; self.now = now }

    func load(force: Bool, settings s: BoardSettings, fetch: () async throws -> BoardSnapshot) async -> BoardSnapshot? {
        if !force, let c = cached, settings == s, now().timeIntervalSince(c.fetchedAt) < ttl { return c }
        do { let fresh = try await fetch(); cached = fresh; settings = s; return fresh }
        catch { return cached }
    }
}

/// De onde vem a organização: o campo dos Ajustes, ou a que o `az devops configure` já usa. A detecção roda uma vez e fica em memória.
@MainActor
enum CIConfig {
    private static var detected: String??
    static var runner: CommandRunning = ShellRunner()

    static func azureOrganization() async -> String? {
        let chosen = Preferences.shared.settings.ciAzureOrg.trimmingCharacters(in: .whitespaces)
        if !chosen.isEmpty { return CIPresentation.organization(fromURL: chosen) ?? chosen }       // aceita o endereço inteiro ou só o nome
        if let d = detected { return d }
        let out = try? await runner.run("az devops configure -l", timeout: 15)
        let org = out.flatMap(CIPresentation.organization(fromAzConfig:))
        if org != nil { detected = .some(org) }
        return org
    }
}

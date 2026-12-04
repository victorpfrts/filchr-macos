import Foundation

/// Lê as respostas JSON do Azure DevOps (API 7.1) e as converte para o modelo do Filchr. Puro: os testes usam JSON escrito à mão.
enum AzureDevOpsParser {
    struct Me: Equatable { let id: String; let name: String }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let isoPlain = ISO8601DateFormatter()
    static func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) ?? isoPlain.date(from: $0) } }

    private static func objects(_ data: Data, key: String = "value") throws -> [[String: Any]] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CIError.network("resposta inesperada") }
        return root[key] as? [[String: Any]] ?? []
    }

    static func me(from data: Data) throws -> Me {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let user = root["authenticatedUser"] as? [String: Any], let id = user["id"] as? String
        else { throw CIError.signedOut("sem usuário autenticado") }
        return Me(id: id, name: user["providerDisplayName"] as? String ?? "")
    }

    static func projects(from data: Data) throws -> [String] { try objects(data).compactMap { $0["name"] as? String } }

    static func branch(_ ref: String?) -> String { (ref ?? "").replacingOccurrences(of: "refs/heads/", with: "") }

    /// Os PRs de uma consulta. `me` marca o meu voto e se sou revisor obrigatório.
    static func pullRequests(from data: Data, org: String, me: Me) throws -> [PullRequestSummary] {
        try objects(data).compactMap { pullRequest($0, org: org, me: me) }
    }

    /// Um PR consultado sozinho (`GET .../pullRequests/{id}`): o mesmo formato de cada item da lista.
    static func pullRequest(from data: Data, org: String, me: Me) throws -> PullRequestSummary {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any], let pr = pullRequest(o, org: org, me: me) else { throw CIError.network("PR inesperado") }
        return pr
    }

    private static func pullRequest(_ o: [String: Any], org: String, me: Me) -> PullRequestSummary? {
        guard let number = o["pullRequestId"] as? Int, let repo = o["repository"] as? [String: Any],
              let repoName = repo["name"] as? String, let project = (repo["project"] as? [String: Any])?["name"] as? String else { return nil }
        var pr = PullRequestSummary(
            provider: .azure, id: "azure:\(org)/\(project)/\(number)", number: number, title: o["title"] as? String ?? "",
            repo: repoName, project: project, sourceBranch: branch(o["sourceRefName"] as? String), targetBranch: branch(o["targetRefName"] as? String),
            author: (o["createdBy"] as? [String: Any])?["displayName"] as? String ?? "", isDraft: o["isDraft"] as? Bool ?? false,
            createdAt: date(o["creationDate"] as? String) ?? .distantPast,
            url: webURL(org: org, project: project, repo: repoName, number: number))
        pr.repoID = repo["id"] as? String ?? ""
        pr.projectID = (repo["project"] as? [String: Any])?["id"] as? String ?? ""
        pr.authorIsMe = ((o["createdBy"] as? [String: Any])?["id"] as? String) == me.id
        pr.isOpen = (o["status"] as? String ?? "active") == "active"
        pr.hasMergeConflicts = (o["mergeStatus"] as? String) == "conflicts"
        for r in o["reviewers"] as? [[String: Any]] ?? [] {
            let vote = r["vote"] as? Int ?? 0
            pr.votes.add(vote)
            let isMe = (r["id"] as? String) == me.id
            if isMe { pr.myVote = vote; pr.iAmRequired = r["isRequired"] as? Bool ?? false }
            if (r["isContainer"] as? Bool) != true { pr.reviewers.append(Reviewer(name: r["displayName"] as? String ?? "", vote: vote, isMe: isMe, isRequired: r["isRequired"] as? Bool ?? false)) }
        }
        return pr
    }

    /// `refs/pull/123/merge` é o nome da branch dos builds de PR.
    static func pullRequestNumber(fromRef ref: String) -> Int? {
        let parts = ref.split(separator: "/")
        guard parts.count >= 3, parts[0] == "refs", parts[1] == "pull" else { return nil }
        return Int(parts[2])
    }

    static func runs(from data: Data, org: String) throws -> [PipelineRunSummary] {
        try objects(data).compactMap { o in
            guard let id = o["id"] as? Int, let project = (o["project"] as? [String: Any])?["name"] as? String else { return nil }
            let sourceBranch = o["sourceBranch"] as? String ?? ""
            let pr = pullRequestNumber(fromRef: sourceBranch)
            let repo = (o["repository"] as? [String: Any])?["name"] as? String ?? ""
            let web = ((o["_links"] as? [String: Any])?["web"] as? [String: Any])?["href"] as? String
            return PipelineRunSummary(
                provider: .azure, id: "azure:\(org)/\(project)/build/\(id)", number: o["buildNumber"] as? String ?? "\(id)",
                definition: (o["definition"] as? [String: Any])?["name"] as? String ?? "", repo: repo, project: project,
                branch: pr.map { "PR #\($0)" } ?? branch(sourceBranch), pullRequestNumber: pr,
                state: state(status: o["status"] as? String, result: o["result"] as? String),
                queuedAt: date(o["queueTime"] as? String) ?? .distantPast, finishedAt: date(o["finishTime"] as? String),
                requestedBy: (o["requestedFor"] as? [String: Any])?["displayName"] as? String ?? "",
                requestedById: (o["requestedFor"] as? [String: Any])?["id"] as? String ?? "", url: web.flatMap(URL.init(string:)))
        }
    }

    static func state(status: String?, result: String?) -> PipelineState {
        switch status {
        case "notStarted": return .queued
        case "inProgress", "cancelling", "postponed": return .running
        default:
            switch result {
            case "succeeded": return .succeeded
            case "partiallySucceeded": return .partial
            case "canceled": return .canceled
            default: return .failed
            }
        }
    }

    /// O endereço do PR no navegador. O nome do projeto e do repositório podem ter espaço ou acento.
    static func webURL(org: String, project: String, repo: String, number: Int) -> URL? {
        func seg(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
        return URL(string: "https://dev.azure.com/\(seg(org))/\(seg(project))/_git/\(seg(repo))/pullrequest/\(number)")
    }

    /// Conversas abertas num PR, de outras pessoas: threads ativas ou pendentes, não apagadas, que começam com um comentário de texto
    /// (as de sistema, como "fulano votou", não contam) e cujo primeiro comentário não é meu.
    static func openThreads(from data: Data, me: Me) throws -> Int {
        try objects(data).filter { t in
            guard (t["isDeleted"] as? Bool) != true, let status = t["status"] as? String, status == "active" || status == "pending",
                  let first = (t["comments"] as? [[String: Any]])?.first else { return false }
            return (first["commentType"] as? String) == "text" && ((first["author"] as? [String: Any])?["id"] as? String) != me.id
        }.count
    }

    /// Aprovações de ambiente pendentes em que eu sou o aprovador. O formato vem da documentação (steps, pipeline.owner) e foi
    /// escrito sem uma aprovação real para conferir: se algo faltar, a aprovação simplesmente não aparece (falha segura).
    static func approvals(from data: Data, org: String, project: String, me: Me) throws -> [PendingApproval] {
        try objects(data).compactMap { o in
            guard let id = o["id"] as? String, (o["status"] as? String) == "pending" else { return nil }
            let steps = o["steps"] as? [[String: Any]] ?? []
            guard steps.contains(where: { (($0["assignedApprover"] as? [String: Any])?["id"] as? String) == me.id && ($0["status"] as? String ?? "pending") == "pending" })
            else { return nil }
            let owner = (o["pipeline"] as? [String: Any])?["owner"] as? [String: Any]
            let web = ((owner?["_links"] as? [String: Any])?["web"] as? [String: Any])?["href"] as? String
            return PendingApproval(id: "azure:\(org)/\(project)/approval/\(id)", pipeline: owner?["name"] as? String ?? "pipeline", project: project,
                                   url: web.flatMap(URL.init(string:)), createdAt: date(o["createdOn"] as? String) ?? .distantPast)
        }
    }

    /// Para o registro: o que veio nas aprovações pendentes, sem conteúdo (só contagens e nomes de campos). Serve para descobrir se o formato real
    /// difere do que o leitor espera, já que ele nunca foi conferido com uma aprovação de verdade.
    static func approvalShape(from data: Data) -> String? {
        guard let list = try? objects(data) else { return "resposta de aprovações ilegível" }
        let pending = list.filter { ($0["status"] as? String) == "pending" }
        guard !pending.isEmpty else { return nil }
        let noSteps = pending.filter { ($0["steps"] as? [[String: Any]])?.isEmpty ?? true }.count
        let keys = Set(pending.flatMap { $0.keys }).sorted().joined(separator: ",")
        return "\(pending.count) aprovação(ões) pendente(s), \(noSteps) sem steps; campos: \(keys)"
    }

    /// A última alteração entre as conversas do PR, contando as de sistema ("fulano votou", "atualizou a branch de origem"): é o que dá a "última atividade".
    static func lastActivity(from data: Data) throws -> Date? {
        try objects(data).filter { ($0["isDeleted"] as? Bool) != true }.flatMap { t -> [Date?] in
            [date(t["lastUpdatedDate"] as? String), date(t["publishedDate"] as? String)]
                + ((t["comments"] as? [[String: Any]]) ?? []).flatMap { [date($0["lastUpdatedDate"] as? String), date($0["publishedDate"] as? String)] }
        }.compactMap { $0 }.max()
    }

    /// As verificações de um PR (build e status externo) a partir das avaliações de política. As outras políticas (revisores, itens ligados,
    /// conversas, estratégia de merge) o Azure mostra em outros lugares e não contam como "checks".
    static func checks(from data: Data) throws -> [PolicyCheck] {
        try objects(data).compactMap { e in
            guard let config = e["configuration"] as? [String: Any], let type = (config["type"] as? [String: Any])?["displayName"] as? String,
                  type == "Build" || type == "Status", (config["isEnabled"] as? Bool ?? true) else { return nil }
            let ctx = e["context"] as? [String: Any] ?? [:]
            let status: PolicyCheck.Status
            switch e["status"] as? String {
            case "approved": status = .approved
            case "rejected": status = .rejected
            case "running": status = .running
            case "broken": status = .broken
            case "notApplicable": status = .notApplicable
            default: status = .queued
            }
            let name = (ctx["buildDefinitionName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? ((config["settings"] as? [String: Any])?["displayName"] as? String) ?? type
            return PolicyCheck(name: name, status: status, isBlocking: config["isBlocking"] as? Bool ?? false, isExpired: ctx["isExpired"] as? Bool ?? false)
        }
    }

    // MARK: Azure Boards

    static func wiqlIDs(from data: Data) throws -> [Int] {
        try objects(data, key: "workItems").compactMap { $0["id"] as? Int }
    }

    /// A cor de cada tipo de item de um projeto (`wit/workitemtypes`): o nome do tipo → a cor em hexadecimal ("CC293D").
    static func workItemTypeColors(from data: Data) throws -> [String: String] {
        var out: [String: String] = [:]
        for o in try objects(data) { if let name = o["name"] as? String, let color = o["color"] as? String, !color.isEmpty { out[name] = color } }
        return out
    }

    /// A descrição do item (HTML do Azure) em texto simples: quebras de parágrafo viram linha, as tags somem, as entidades comuns voltam a ser
    /// caractere e o espaço sobrando é colapsado. Cortada em `limit` caracteres, com reticências.
    static func plainText(fromHTML html: String, limit: Int = 600) -> String {
        guard !html.isEmpty else { return "" }
        var s = html.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<li[^>]*>", with: "• ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"] { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
        s = s.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return s.count > limit ? String(s.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : s
    }

    /// Os estados de um tipo de item (`wit/workitemtypes/{tipo}/states`), na ordem em que o Azure os devolve, com a categoria de cada um.
    static func workflowStates(from data: Data) throws -> [WorkflowState] {
        try objects(data).compactMap { o in
            guard let name = o["name"] as? String, !name.isEmpty else { return nil }
            return WorkflowState(name: name, category: StateCategory(azure: o["category"] as? String ?? ""))
        }
    }

    /// Itens de trabalho (consulta em lote com `$expand=relations`) e as chaves dos PRs ligados a cada um.
    struct ParsedWorkItem { var item: WorkItemSummary; var prKeys: [PRKey] }
    struct PRKey: Hashable { let repoID: String; let number: Int }

    static func workItems(from data: Data, org: String, me: Me) throws -> [ParsedWorkItem] {
        try objects(data).compactMap { o in
            guard let id = o["id"] as? Int, let f = o["fields"] as? [String: Any] else { return nil }
            let project = f["System.TeamProject"] as? String ?? ""
            let assigned = f["System.AssignedTo"] as? [String: Any]
            let changed = date(f["Microsoft.VSTS.Common.StateChangeDate"] as? String) ?? date(f["System.ChangedDate"] as? String) ?? .distantPast
            func seg(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
            let item = WorkItemSummary(
                id: "azure:\(org)/\(project)/wi/\(id)", number: id, title: f["System.Title"] as? String ?? "", type: f["System.WorkItemType"] as? String ?? "",
                state: f["System.State"] as? String ?? "", project: project, assignedTo: assigned?["displayName"] as? String,
                assignedToMe: (assigned?["id"] as? String) == me.id, stateChangedAt: changed,
                url: URL(string: "https://dev.azure.com/\(seg(org))/\(seg(project))/_workitems/edit/\(id)"))
            var item2 = item; item2.updatedAt = date(f["System.ChangedDate"] as? String)
            item2.summary = plainText(fromHTML: f["System.Description"] as? String ?? "")
            let keys = (o["relations"] as? [[String: Any]] ?? []).compactMap { r -> PRKey? in
                guard (r["rel"] as? String) == "ArtifactLink", let url = r["url"] as? String, let range = url.range(of: "PullRequestId/") else { return nil }
                let parts = String(url[range.upperBound...]).removingPercentEncoding?.split(separator: "/").map(String.init) ?? []   // projectId/repoId/prId
                guard parts.count == 3, let n = Int(parts[2]) else { return nil }
                return PRKey(repoID: parts[1], number: n)
            }
            return ParsedWorkItem(item: item2, prKeys: keys)
        }
    }
}

import XCTest
@testable import Filchr

private enum BoardFixture {
    static func item(id: Int, state: String = "Code Review", assignedTo: (String, String)? = nil, prs: [(String, Int)] = [], project: String = "Acme", changed: String = "2026-10-01T10:00:00Z", type: String = "Enabler") -> String {
        let a = assignedTo.map { #","System.AssignedTo":{"id":"\#($0.0)","displayName":"\#($0.1)"}"# } ?? ""
        let rels = prs.map { #"{"rel":"ArtifactLink","url":"vstfs:///Git/PullRequestId/proj-id%2F\#($0.0)%2F\#($0.1)","attributes":{"name":"Pull Request"}}"# }
            + [#"{"rel":"System.LinkTypes.Hierarchy-Reverse","url":"https://x/1"}"#]
        return #"{"id":\#(id),"fields":{"System.Title":"Item \#(id)","System.State":"\#(state)","System.WorkItemType":"\#(type)","System.TeamProject":"\#(project)","Microsoft.VSTS.Common.StateChangeDate":"\#(changed)"\#(a)},"relations":[\#(rels.joined(separator: ","))]}"#
    }
    static func list(_ items: [String]) -> String { #"{"count":\#(items.count),"value":[\#(items.joined(separator: ","))]}"# }
    static func wiql(_ ids: [Int]) -> String { #"{"workItems":[\#(ids.map { #"{"id":\#($0)}"# }.joined(separator: ","))]}"# }
    static func pr(id: Int, repoID: String, status: String = "active", author: String = "autor", reviewers: [(String, Int)] = [], draft: Bool = false) -> String {
        let revs = reviewers.map { #"{"id":"\#($0.0)","vote":\#($0.1)}"# }.joined(separator: ",")
        return #"{"pullRequestId":\#(id),"title":"PR \#(id)","status":"\#(status)","isDraft":\#(draft),"creationDate":"2026-10-01T10:00:00Z","sourceRefName":"refs/heads/a","targetRefName":"refs/heads/main","createdBy":{"id":"\#(author)","displayName":"Autor"},"repository":{"id":"\#(repoID)","name":"backend","project":{"name":"Acme"}},"reviewers":[\#(revs)]}"#
    }
}

final class AzureBoardParserTests: XCTestCase {
    private let me = AzureDevOpsParser.Me(id: "me-1", name: "Eu")

    func testWorkItemsParseFieldsAssigneeAndPullRequestLinks() throws {
        let json = BoardFixture.list([
            BoardFixture.item(id: 4602, assignedTo: ("me-1", "Eu"), prs: [("repoA", 3640), ("repoB", 3641)]),
            BoardFixture.item(id: 4570, assignedTo: ("x", "Diego"), prs: [])])
        let items = try AzureDevOpsParser.workItems(from: Data(json.utf8), org: "org", me: me)
        XCTAssertEqual(items.map(\.item.number), [4602, 4570])
        let a = items[0]
        XCTAssertEqual(a.item.id, "azure:org/Acme/wi/4602"); XCTAssertEqual(a.item.state, "Code Review"); XCTAssertEqual(a.item.type, "Enabler")
        XCTAssertTrue(a.item.assignedToMe); XCTAssertEqual(a.item.assignedTo, "Eu")
        XCTAssertEqual(a.prKeys, [AzureDevOpsParser.PRKey(repoID: "repoA", number: 3640), AzureDevOpsParser.PRKey(repoID: "repoB", number: 3641)], "só o link de PR conta, não o de hierarquia")
        XCTAssertEqual(a.item.url?.absoluteString, "https://dev.azure.com/org/Acme/_workitems/edit/4602")
        XCTAssertFalse(items[1].item.assignedToMe); XCTAssertTrue(items[1].prKeys.isEmpty)
        XCTAssertGreaterThan(a.item.stateChangedAt.timeIntervalSince1970, 0, "a data da mudança de estado foi lida")
    }

    func testAnUnassignedItemAndMissingFieldsDoNotBreak() throws {
        let json = #"{"value":[{"id":1,"fields":{"System.State":"New"}},{"nope":true}]}"#
        let items = try AzureDevOpsParser.workItems(from: Data(json.utf8), org: "o", me: me)
        XCTAssertEqual(items.count, 1); XCTAssertNil(items[0].item.assignedTo); XCTAssertFalse(items[0].item.assignedToMe)
    }

    func testSinglePullRequestAndWiqlIDs() throws {
        let pr = try AzureDevOpsParser.pullRequest(from: Data(BoardFixture.pr(id: 3640, repoID: "repoA", author: "me-1", reviewers: [("a", 10)]).utf8), org: "org", me: me)
        XCTAssertEqual(pr.repoID, "repoA"); XCTAssertTrue(pr.authorIsMe); XCTAssertTrue(pr.isOpen); XCTAssertEqual(pr.votes.approved, 1)
        let done = try AzureDevOpsParser.pullRequest(from: Data(BoardFixture.pr(id: 1, repoID: "r", status: "completed").utf8), org: "org", me: me)
        XCTAssertFalse(done.isOpen)
        XCTAssertThrowsError(try AzureDevOpsParser.pullRequest(from: Data("{}".utf8), org: "o", me: me))
        XCTAssertEqual(try AzureDevOpsParser.wiqlIDs(from: Data(BoardFixture.wiql([5, 6]).utf8)), [5, 6])
        XCTAssertEqual(try AzureDevOpsParser.wiqlIDs(from: Data("{}".utf8)), [])
    }

    func testBoardSettingsDefaultsAndParsing() {
        XCTAssertEqual(BoardSettings().reviewState, "Code Review")
        var s = LayoutSettings(); s.ciReviewState = "  Em revisão "; s.ciClosedStates = "Feito, Cancelado ,, "
        XCTAssertEqual(BoardSettings(s).reviewState, "Em revisão"); XCTAssertEqual(BoardSettings(s).closedStates, ["Feito", "Cancelado"])
        s.ciReviewState = ""; s.ciClosedStates = ""
        XCTAssertEqual(BoardSettings(s), BoardSettings(), "vazio volta ao padrão")
    }

    func testStageSettingsDefaultsListsAndLimits() {
        let d = BoardSettings()
        XCTAssertEqual(d.teamStages, ["Em desenvolvimento", "Code Review"]); XCTAssertEqual(d.stageOrder, [])
        XCTAssertEqual(d.staleDays, 2); XCTAssertEqual(d.criticalDays, 7)
        var s = LayoutSettings(); s.ciStageOrder = " In Progress , Em desenvolvimento ,"; s.ciTodosStages = "Homologação"; s.ciReviewState = "Em revisão"
        s.ciStaleDays = 5; s.ciCriticalDays = 3
        let b = BoardSettings(s)
        XCTAssertEqual(b.stageOrder, ["In Progress", "Em desenvolvimento"]); XCTAssertEqual(b.teamStages, ["Homologação"])
        XCTAssertEqual(b.queriedStages, ["Homologação", "Em revisão"], "a etapa de revisão entra sempre na consulta")
        XCTAssertEqual(b.criticalDays, 5, "o crítico não fica abaixo do parado")
        s.ciTodosStages = " , "; XCTAssertEqual(BoardSettings(s).teamStages, d.teamStages, "vazio volta ao padrão")
        s.ciTodosStages = "Em revisão, em REVISÃO"; XCTAssertEqual(BoardSettings(s).queriedStages, ["Em revisão"], "sem repetir a etapa de revisão")
    }

    func testWorkflowStatesKeepTheAzureOrderAndCategory() throws {
        let json = #"{"count":3,"value":[{"name":"New","color":"b2b2b2","category":"Proposed"},{"name":"Code Review","category":"InProgress"},{"name":"Done","category":"Completed"},{"color":"x"}]}"#
        let states = try AzureDevOpsParser.workflowStates(from: Data(json.utf8))
        XCTAssertEqual(states, [WorkflowState(name: "New", category: .proposed), WorkflowState(name: "Code Review", category: .inProgress), WorkflowState(name: "Done", category: .completed)])
    }
}

private final class RoutedHTTP: HTTPFetching, @unchecked Sendable {
    var routes: [(match: String, status: Int, body: String)] = []
    private let lock = NSLock()                              // o cliente consulta em paralelo: sem trava, o array estoura (já derrubou o xctest)
    private var log: [URLRequest] = []
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return log }
    func fetch(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        lock.lock(); log.append(request); lock.unlock()
        let url = request.url!.absoluteString
        guard let r = routes.first(where: { url.contains($0.match) }) else { return (Data("{}".utf8), 404) }
        return (Data(r.body.utf8), r.status)
    }
}
private struct Tok: AccessTokenProviding { func token() async throws -> String { "t" } }

final class AzureBoardClientTests: XCTestCase {
    private let me = AzureDevOpsParser.Me(id: "me-1", name: "Eu")

    private func rig() -> (AzureDevOpsClient, RoutedHTTP) {
        let h = RoutedHTTP()
        h.routes = [
            ("/_apis/wit/wiql", 200, BoardFixture.wiql([4602, 4570, 4533])),      // a mesma resposta para as duas consultas: união sem duplicar
            ("/_apis/wit/workitems", 200, BoardFixture.list([
                BoardFixture.item(id: 4602, assignedTo: ("x", "Diego"), prs: [("repoA", 3640), ("repoB", 3641)], changed: "2026-10-01T10:00:00Z"),
                BoardFixture.item(id: 4570, assignedTo: ("x", "Romero"), prs: []),
                BoardFixture.item(id: 4533, state: "Em análise", assignedTo: ("me-1", "Eu"), prs: [])])),
            ("repositories/repoB/pullRequests/3641", 200, BoardFixture.pr(id: 3641, repoID: "repoB", reviewers: [("me-1", 10)])),
            ("/_apis/build/builds", 200, #"{"value":[{"id":9,"buildNumber":"2026.9","status":"completed","result":"failed","sourceBranch":"refs/pull/3640/merge","queueTime":"2026-10-03T12:00:00Z","definition":{"name":"ci"},"repository":{"name":"backend"},"project":{"name":"Acme"},"requestedFor":{"id":"x","displayName":"X"}}]}"#)]
        return (AzureDevOpsClient(org: "org", tokens: Tok(), http: h), h)
    }
    private func known() -> [PullRequestSummary] {
        let pr = try! AzureDevOpsParser.pullRequest(from: Data(BoardFixture.pr(id: 3640, repoID: "repoA", reviewers: [("me-1", 0)]).utf8), org: "org", me: me)
        return [pr]
    }

    func testBoardJoinsItemsToPullRequestsAndReadsTheBuildOfWhatINeedToReview() async throws {
        let (client, http) = rig()
        let b = try await client.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known())
        XCTAssertEqual(Set(b.reviewItems.map(\.number)), [4602, 4570], "revisão é o item cujo estado é o de revisão; o 4533 está em outra etapa")
        let item = b.reviewItems.first { $0.number == 4602 }!
        XCTAssertEqual(item.linkedPRCount, 2); XCTAssertEqual(item.linkedPRs.map(\.number), [3640, 3641])
        XCTAssertTrue(item.needsMyReview, "o 3640 espera o meu voto (já conhecido, sem nova consulta); o 3641 eu já aprovei")
        XCTAssertEqual(item.latestBuilds.count, 1); XCTAssertEqual(item.latestBuilds.values.first?.state, .failed)
        XCTAssertFalse(http.requests.contains { $0.url!.absoluteString.contains("repositories/repoA/pullRequests/3640") }, "o PR conhecido não é buscado de novo")
        XCTAssertTrue(http.requests.contains { $0.url!.absoluteString.contains("repositories/repoB/pullRequests/3641") })
        XCTAssertEqual(Set(b.myItems.map(\.number)), [4602, 4570, 4533], "no meu nome vem da consulta própria")
        XCTAssertTrue(b.reviewItems.first { $0.number == 4570 }!.linkedPRs.isEmpty)
    }

    func testOnlyWiqlIsAPostAndEverythingElseIsAGet() async throws {
        let (client, http) = rig()
        _ = try await client.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known())
        for r in http.requests {
            if r.url!.absoluteString.contains("/_apis/wit/wiql") { XCTAssertEqual(r.httpMethod, "POST"); XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json") }
            else { XCTAssertEqual(r.httpMethod, "GET", r.url!.absoluteString) }
        }
        let bodies = http.requests.compactMap { $0.httpBody.flatMap { String(data: $0, encoding: .utf8) } }
        XCTAssertTrue(bodies.contains { $0.contains("@Me") && $0.contains("NOT IN") }, "no meu nome: exclui os concluídos")
        XCTAssertTrue(bodies.contains { $0.contains("[System.State] IN ('Em desenvolvimento', 'Code Review')") }, "o time: pelas etapas escolhidas, com a de revisão sempre")
    }

    private static let enablerStates = #"{"value":[{"name":"New","category":"Proposed"},{"name":"Em desenvolvimento","category":"InProgress"},{"name":"Code Review","category":"InProgress"},{"name":"Done","category":"Completed"}]}"#

    func testBoardDiscoversTheStatesOfTheTypesItReadsAndOrdersTheStages() async throws {
        let (client, http) = rig()
        http.routes.insert(("/_apis/wit/workitemtypes/Enabler/states", 200, Self.enablerStates), at: 0)
        let b = try await client.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known())
        XCTAssertEqual(b.flows["Acme|Enabler"]?.map(\.name), ["New", "Em desenvolvimento", "Code Review", "Done"])
        XCTAssertGreaterThan(b.flowsFetchedAt, .distantPast)
        XCTAssertEqual(b.stageOrder(manual: []), ["New", "Em desenvolvimento", "Code Review", "Done"])
        XCTAssertEqual(http.requests.filter { $0.url!.absoluteString.contains("/workitemtypes/") }.count, 1, "uma vez por tipo, não por item")
        XCTAssertTrue(http.requests.allSatisfy { $0.url!.absoluteString.contains("/wiql") || $0.httpMethod == "GET" })
    }

    func testDiscoveryIsReusedUntilItExpiresAndAFailureDoesNotBreakTheBoard() async throws {
        let (client, http) = rig()
        http.routes.insert(("/_apis/wit/workitemtypes/Enabler/states", 200, Self.enablerStates), at: 0)
        let first = try await client.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known())
        func statesCalls() -> Int { http.requests.filter { $0.url!.absoluteString.contains("/workitemtypes/") }.count }
        let again = try await client.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known(), previous: first)
        XCTAssertEqual(statesCalls(), 1, "o board anterior ainda é recente: não busca de novo"); XCTAssertEqual(again.flows, first.flows)
        var late = AzureDevOpsClient(org: "org", tokens: Tok(), http: http); late.now = { Date().addingTimeInterval(AzureDevOpsClient.flowsTTL + 60) }
        _ = try await late.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known(), previous: first)
        XCTAssertEqual(statesCalls(), 2, "passou o prazo: lê de novo")
        let (noRoute, _) = rig()      // sem rota para os estados: o servidor responde erro, o board sai sem a ordem própria
        let b = try await noRoute.board(settings: BoardSettings(), me: me, projects: ["Acme"], known: known())
        XCTAssertTrue(b.flows.isEmpty); XCTAssertEqual(b.flowsFetchedAt, .distantPast)
        XCTAssertEqual(Set(b.stageOrder(manual: [])), ["Code Review", "Em análise"], "sem descoberta valem os estados que aparecem nos itens")
        XCTAssertEqual(b.stageOrder(manual: ["Em análise"]).first, "Em análise", "e o ajuste manual continua na frente")
        XCTAssertFalse(b.teamItems.isEmpty)
    }

    func testTeamItemsAreTheOnesInTheChosenStagesOfAnyone() async throws {
        let (client, _) = rig()
        var s = BoardSettings(); s.teamStages = ["Em análise"]
        let b = try await client.board(settings: s, me: me, projects: ["Acme"], known: known())
        XCTAssertEqual(Set(b.teamItems.map(\.number)), [4602, 4570, 4533], "as etapas escolhidas e a de revisão, de qualquer pessoa")
        XCTAssertEqual(Set(b.reviewItems.map(\.number)), [4602, 4570])
        s.teamStages = ["Homologação"]
        let c = try await client.board(settings: s, me: me, projects: ["Acme"], known: known())
        XCTAssertEqual(Set(c.teamItems.map(\.number)), [4602, 4570], "só a de revisão e a escolhida (que aqui não tem item)")
    }

    func testStateNamesWithQuotesAreEscapedInTheQuery() async throws {
        let (client, http) = rig()
        var s = BoardSettings(); s.reviewState = "Revisão 'final'"
        _ = try await client.board(settings: s, me: me, projects: ["Acme"], known: [])
        let bodies = http.requests.compactMap { $0.httpBody.flatMap { String(data: $0, encoding: .utf8) } }
        XCTAssertTrue(bodies.contains { $0.contains("Revisão ''final''") }, "aspa simples duplicada: o nome não quebra nem injeta na consulta")
    }

    func testBoardLoaderCachesFallsBackAndReloadsWhenSettingsChange() async {
        var clock = Date(timeIntervalSince1970: 1_000)
        let loader = BoardLoader(ttl: 300, now: { clock })
        var calls = 0; var fail = false
        func fetch() async throws -> BoardSnapshot { calls += 1; if fail { throw CIError.http(500) }; var b = BoardSnapshot(); b.fetchedAt = clock; return b }
        let a = await loader.load(force: false, settings: BoardSettings(), fetch: fetch); XCTAssertNotNil(a); XCTAssertEqual(calls, 1)
        clock = clock.addingTimeInterval(100); _ = await loader.load(force: false, settings: BoardSettings(), fetch: fetch); XCTAssertEqual(calls, 1, "dentro do prazo: usa o guardado")
        var other = BoardSettings(); other.reviewState = "Revisão"
        _ = await loader.load(force: false, settings: other, fetch: fetch); XCTAssertEqual(calls, 2, "trocou o estado nos Ajustes: lê de novo")
        clock = clock.addingTimeInterval(400); fail = true
        let kept = await loader.load(force: false, settings: other, fetch: fetch)
        XCTAssertEqual(calls, 3); XCTAssertNotNil(kept, "a leitura falhou: vale o último board")
        _ = await loader.load(force: true, settings: other, fetch: fetch); XCTAssertEqual(calls, 4, "à força")
    }
}

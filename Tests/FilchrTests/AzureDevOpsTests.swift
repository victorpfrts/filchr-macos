import XCTest
@testable import Filchr

/// JSON escrito à mão no formato da API 7.1 (sem dados reais).
private enum Fixture {
    static let me = #"{"authenticatedUser":{"id":"me-1","providerDisplayName":"Victor Teste"}}"#
    static let projects = #"{"count":2,"value":[{"name":"Acme"},{"name":"Plano Legal"}]}"#
    static func pr(id: Int, repo: String = "backend", project: String = "Acme", draft: Bool = false, merge: String = "succeeded",
                   votes: [(String, Int, Bool)] = [], created: String = "2026-10-01T10:00:00.5Z") -> String {
        let revs = votes.map { #"{"id":"\#($0.0)","vote":\#($0.1),"isRequired":\#($0.2)}"# }.joined(separator: ",")
        return #"{"pullRequestId":\#(id),"title":"PR \#(id)","status":"active","isDraft":\#(draft),"mergeStatus":"\#(merge)","creationDate":"\#(created)","sourceRefName":"refs/heads/feat/x","targetRefName":"refs/heads/main","createdBy":{"displayName":"Ana"},"repository":{"id":"repo-id","name":"\#(repo)","project":{"id":"proj-id","name":"\#(project)"}},"reviewers":[\#(revs)]}"#
    }
    static func list(_ items: [String]) -> String { #"{"count":\#(items.count),"value":[\#(items.joined(separator: ","))]}"# }
    static func build(id: Int, status: String = "completed", result: String? = "succeeded", branch: String = "refs/heads/main", by: String = "me-1", project: String = "Acme") -> String {
        let r = result.map { #""result":"\#($0)","# } ?? ""
        return #"{"id":\#(id),"buildNumber":"2026.\#(id)","status":"\#(status)",\#(r)"sourceBranch":"\#(branch)","queueTime":"2026-10-03T12:00:00Z","finishTime":"2026-10-03T12:05:00Z","definition":{"name":"ci-backend"},"repository":{"name":"backend"},"project":{"name":"\#(project)"},"requestedFor":{"id":"\#(by)","displayName":"Victor Teste"},"_links":{"web":{"href":"https://dev.azure.com/org/Acme/_build/results?buildId=\#(id)"}}}"#
    }
}

final class AzureDevOpsParserTests: XCTestCase {
    private let me = AzureDevOpsParser.Me(id: "me-1", name: "Victor Teste")

    func testMeAndProjects() throws {
        XCTAssertEqual(try AzureDevOpsParser.me(from: Data(Fixture.me.utf8)), me)
        XCTAssertEqual(try AzureDevOpsParser.projects(from: Data(Fixture.projects.utf8)), ["Acme", "Plano Legal"])
        XCTAssertThrowsError(try AzureDevOpsParser.me(from: Data("{}".utf8)), "sem usuário: é como o Azure responde sem login")
    }

    func testPullRequestFieldsVotesAndMyVote() throws {
        let json = Fixture.list([
            Fixture.pr(id: 7, merge: "conflicts", votes: [("me-1", 0, true), ("a", 10, false), ("b", -5, false), ("c", -10, false), ("d", 5, false)]),
            Fixture.pr(id: 8, draft: true, votes: [("me-1", 0, false)]),
            Fixture.pr(id: 9, votes: [("x", 10, false)])])
        let prs = try AzureDevOpsParser.pullRequests(from: Data(json.utf8), org: "org", me: me)
        XCTAssertEqual(prs.map(\.number), [7, 8, 9])
        let a = prs[0]
        XCTAssertEqual(a.id, "azure:org/Acme/7"); XCTAssertEqual(a.sourceBranch, "feat/x"); XCTAssertEqual(a.targetBranch, "main")
        XCTAssertEqual(a.myVote, 0); XCTAssertTrue(a.iAmRequired); XCTAssertTrue(a.hasMergeConflicts); XCTAssertEqual(a.author, "Ana")
        XCTAssertEqual(a.votes, ReviewVotes(approved: 2, waitingForAuthor: 1, rejected: 1, noVote: 1), "10 e 5 aprovam; -5 aguarda o autor; -10 rejeita")
        XCTAssertTrue(a.waitsForMyReview)
        XCTAssertFalse(prs[1].waitsForMyReview, "rascunho não entra na fila de revisão")
        XCTAssertNil(prs[2].myVote); XCTAssertFalse(prs[2].waitsForMyReview, "não sou revisor deste")
        XCTAssertGreaterThan(a.createdAt.timeIntervalSince1970, 0, "a data foi lida")
        XCTAssertEqual(a.url?.absoluteString, "https://dev.azure.com/org/Acme/_git/backend/pullrequest/7")
    }

    func testWebURLEscapesSpacesAndAccents() {
        XCTAssertEqual(AzureDevOpsParser.webURL(org: "minha org", project: "Plano Legal", repo: "repo ção", number: 3)?.absoluteString,
                       "https://dev.azure.com/minha%20org/Plano%20Legal/_git/repo%20%C3%A7%C3%A3o/pullrequest/3")
    }

    func testBuildsStateAndPullRequestBranches() throws {
        let json = Fixture.list([
            Fixture.build(id: 1), Fixture.build(id: 2, result: "failed"), Fixture.build(id: 3, result: "partiallySucceeded"),
            Fixture.build(id: 4, status: "inProgress", result: nil, branch: "refs/pull/3606/merge"), Fixture.build(id: 5, status: "notStarted", result: nil),
            Fixture.build(id: 6, result: "canceled")])
        let runs = try AzureDevOpsParser.runs(from: Data(json.utf8), org: "org")
        XCTAssertEqual(runs.map(\.state), [.succeeded, .failed, .partial, .running, .queued, .canceled])
        XCTAssertEqual(runs[3].branch, "PR #3606"); XCTAssertEqual(runs[3].pullRequestNumber, 3606)
        XCTAssertEqual(runs[0].branch, "main"); XCTAssertNil(runs[0].pullRequestNumber)
        XCTAssertEqual(runs[0].requestedById, "me-1"); XCTAssertEqual(runs[0].url?.absoluteString, "https://dev.azure.com/org/Acme/_build/results?buildId=1")
        XCTAssertTrue(PipelineState.failed.isFinished); XCTAssertFalse(PipelineState.running.isFinished)
    }

    func testPullRequestNumberFromRef() {
        XCTAssertEqual(AzureDevOpsParser.pullRequestNumber(fromRef: "refs/pull/12/merge"), 12)
        XCTAssertNil(AzureDevOpsParser.pullRequestNumber(fromRef: "refs/heads/main")); XCTAssertNil(AzureDevOpsParser.pullRequestNumber(fromRef: ""))
    }
}

private struct FakeTokens: AccessTokenProviding {
    var value = "tok-123"; var fail: CIError?
    func token() async throws -> String { if let fail { throw fail }; return value }
}
private final class FakeHTTP: HTTPFetching, @unchecked Sendable {
    var responses: [(match: String, status: Int, body: String)] = []
    private let lock = NSLock()                              // o cliente consulta em paralelo: sem trava, o array estoura (já derrubou o xctest)
    private var log: [URLRequest] = []
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return log }
    func fetch(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        lock.lock(); log.append(request); lock.unlock()
        let url = request.url!.absoluteString
        guard let r = responses.first(where: { url.contains($0.match) }) else { return (Data("{}".utf8), 404) }
        return (Data(r.body.utf8), r.status)
    }
}

final class AzureDevOpsClientTests: XCTestCase {
    private func rig(_ http: FakeHTTP, tokens: AccessTokenProviding = FakeTokens()) -> AzureDevOpsClient {
        AzureDevOpsClient(org: "org", tokens: tokens, http: http, now: { Date(timeIntervalSince1970: 1_000) })
    }
    private func happy() -> FakeHTTP {
        let h = FakeHTTP()
        h.responses = [
            ("connectionData", 200, Fixture.me),
            ("creatorId=me-1", 200, Fixture.list([Fixture.pr(id: 1, votes: [("a", 10, false)])])),
            ("reviewerId=me-1", 200, Fixture.list([Fixture.pr(id: 2, votes: [("me-1", 0, true)], created: "2026-10-02T10:00:00Z"), Fixture.pr(id: 3, votes: [("me-1", 10, false)], created: "2026-10-03T10:00:00Z")])),
            ("_apis/projects", 200, Fixture.projects),
            ("/Acme/_apis/build/builds", 200, Fixture.list([Fixture.build(id: 10), Fixture.build(id: 11, by: "outra-pessoa")])),
            ("Plano%20Legal/_apis/build/builds", 200, Fixture.list([Fixture.build(id: 12, project: "Plano Legal")]))]
        return h
    }

    func testSnapshotCollectsMyPRsReviewsAndOnlyMyRuns() async throws {
        let h = happy()
        let s = try await rig(h).snapshot()
        XCTAssertEqual(s.myPullRequests.map(\.number), [1])
        XCTAssertEqual(s.reviewRequests.map(\.number), [3, 2], "mais novos primeiro")
        XCTAssertEqual(s.reviewsWaitingForMe.map(\.number), [2], "o 3 eu já aprovei")
        XCTAssertEqual(Set(s.myRuns.map(\.number)), ["2026.10", "2026.12"], "a execução de outra pessoa não entra")
        XCTAssertEqual(s.fetchedAt, Date(timeIntervalSince1970: 1_000))
    }

    func testMyPullRequestsCarryTheirCIChecksFromThePolicyEvaluations() async throws {
        let h = happy()
        h.responses.insert(("policy/evaluations", 200, #"{"value":[{"status":"queued","configuration":{"isBlocking":true,"isEnabled":true,"type":{"displayName":"Build"}},"context":{"isExpired":true,"buildDefinitionName":"ci (pr)"}},{"status":"approved","configuration":{"isBlocking":true,"type":{"displayName":"Work item linking"}}}]}"#), at: 0)
        let s = try await rig(h).snapshot()
        XCTAssertEqual(s.myPullRequests[0].checks.count, 1, "só o build é check")
        XCTAssertEqual(s.myPullRequests[0].checksState, .expired)
        XCTAssertTrue(h.requests.contains { $0.url!.absoluteString.contains("policy/evaluations") && $0.url!.absoluteString.contains("CodeReviewId") })
        XCTAssertTrue(s.reviewRequests.allSatisfy { $0.checks.isEmpty }, "só os meus PRs pagam essa consulta")
    }

    func testEveryRequestIsAReadOnlyGetWithTheBearerToken() async throws {
        let h = happy(); _ = try await rig(h).snapshot()
        XCTAssertFalse(h.requests.isEmpty)
        for r in h.requests {
            XCTAssertEqual(r.httpMethod, "GET", "o Filchr só lê")
            XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
            XCTAssertTrue(r.url!.absoluteString.hasPrefix("https://dev.azure.com/org/"))
        }
        XCTAssertTrue(h.requests.contains { $0.url!.absoluteString.contains("Plano%20Legal/_apis/build") }, "projeto com espaço vai escapado")
        XCTAssertTrue(h.requests.filter { $0.url!.absoluteString.contains("/_apis/build/builds") }.allSatisfy { $0.url!.absoluteString.contains("requestedFor=me-1") }, "o filtro por autor vai na consulta: sem ele só as 30 mais novas da organização, quase todas de outras pessoas")
    }

    func testErrorsAreMappedToWhatTheScreenCanSay() async {
        let h401 = FakeHTTP(); h401.responses = [("connectionData", 401, "{}")]
        do { _ = try await rig(h401).snapshot(); XCTFail() } catch { XCTAssertEqual((error as? CIError), .signedOut("HTTP 401")) }
        let h500 = FakeHTTP(); h500.responses = [("connectionData", 500, "{}")]
        do { _ = try await rig(h500).snapshot(); XCTFail() } catch { XCTAssertEqual((error as? CIError), .http(500)) }
        do { _ = try await rig(happy(), tokens: FakeTokens(fail: .signedOut("sem az"))).snapshot(); XCTFail() } catch { XCTAssertEqual((error as? CIError), .signedOut("sem az")) }
        XCTAssertTrue(CIError.signedOut("x").message.contains("az login")); XCTAssertTrue(CIError.http(403).message.contains("az login"))
    }
}

final class AzCliTokenProviderTests: XCTestCase {
    private final class FakeRunner: CommandRunning, @unchecked Sendable {
        var calls = 0; var output = #"{"t":"abc","e":"2026-10-03 17:00:40.000000"}"#; var fail = false
        func run(_ command: String, timeout: TimeInterval) async throws -> String {
            calls += 1; if fail { throw CIError.signedOut("não logado") }; return output
        }
    }

    func testTokenIsCachedUntilNearExpiryThenRenewed() async throws {
        let r = FakeRunner()
        let expiry = AzCliTokenProvider.expiry("2026-10-03 17:00:40.000000")!
        var clock = expiry.addingTimeInterval(-3_000)
        let p = AzCliTokenProvider(runner: r, now: { clock })
        let a = try await p.token(), b = try await p.token()
        XCTAssertEqual(a, "abc"); XCTAssertEqual(b, "abc"); XCTAssertEqual(r.calls, 1, "reaproveita o token em memória")
        clock = expiry.addingTimeInterval(-100)          // dentro da margem de 5 min
        _ = try await p.token(); XCTAssertEqual(r.calls, 2, "perto de vencer, pede outro")
    }

    func testFailuresAndBadAnswersMeanSignedOut() async {
        let r = FakeRunner(); r.fail = true
        do { _ = try await AzCliTokenProvider(runner: r).token(); XCTFail() } catch { XCTAssertEqual(error as? CIError, .signedOut("não logado")) }
        let bad = FakeRunner(); bad.output = "{}"
        do { _ = try await AzCliTokenProvider(runner: bad).token(); XCTFail() } catch { XCTAssertTrue((error as? CIError).map { if case .signedOut = $0 { return true }; return false } ?? false) }
    }

    func testExpiryParsesTheAzFormatAndIso() {
        XCTAssertNotNil(AzCliTokenProvider.expiry("2026-10-03 17:00:40.000000")); XCTAssertNotNil(AzCliTokenProvider.expiry("2026-10-03 17:00:40"))
        XCTAssertNotNil(AzCliTokenProvider.expiry("2026-10-03T17:00:40Z")); XCTAssertNil(AzCliTokenProvider.expiry("ontem"))
    }
}

@MainActor
final class CIStoreTests: XCTestCase {
    private var calls = 0
    private func store(_ result: @escaping () throws -> CISnapshot, clock: @escaping () -> Date = { Date(timeIntervalSince1970: 1_000) }) -> CIStore {
        CIStore(fetch: { [unowned self] _ in self.calls += 1; return try result() }, now: clock)
    }

    func testReadyThenThrottledThenForced() async {
        var snap = CISnapshot(); snap.fetchedAt = Date(timeIntervalSince1970: 1_000)
        var t = Date(timeIntervalSince1970: 1_000)
        let s = store({ snap }, clock: { t })
        XCTAssertEqual(s.state, .idle)
        await s.refresh(); XCTAssertEqual(s.state, .ready(snap)); XCTAssertEqual(calls, 1)
        t = t.addingTimeInterval(10); await s.refresh(); XCTAssertEqual(calls, 1, "dentro do prazo mínimo: não consulta")
        await s.refresh(force: true); XCTAssertEqual(calls, 2)
        t = t.addingTimeInterval(CIStore.minInterval + 1); await s.refresh(); XCTAssertEqual(calls, 3, "passou o prazo")
    }

    func testAFailureKeepsTheLastGoodSnapshotAndExplainsTheError() async {
        var snap = CISnapshot(); snap.myPullRequests = []; snap.fetchedAt = Date(timeIntervalSince1970: 1)
        var fail = false
        let s = store({ if fail { throw CIError.signedOut("x") }; return snap })
        await s.refresh(force: true); fail = true
        await s.refresh(force: true)
        XCTAssertEqual(s.state, .failed(.signedOut("x"), previous: snap))
        XCTAssertEqual(s.snapshot, snap, "a tela continua mostrando o que sabia")
    }

    func testFirstFailureHasNoSnapshotAndUnknownErrorsBecomeNetwork() async {
        struct Boom: Error {}
        let s = store({ throw Boom() })
        await s.refresh(force: true)
        if case .failed(.network, let prev) = s.state { XCTAssertNil(prev) } else { XCTFail("\(s.state)") }
        XCTAssertNil(s.snapshot)
    }
}

final class ApprovalShapeTests: XCTestCase {
    func testShapeReportsCountsAndFieldNamesOnly() {
        let json = #"{"value":[{"id":"a","status":"pending","secret":"x"},{"id":"b","status":"approved"}]}"#.data(using: .utf8)!
        let s = AzureDevOpsParser.approvalShape(from: json)
        XCTAssertEqual(s, "1 aprovação(ões) pendente(s), 1 sem steps; campos: id,secret,status")
        XCTAssertNil(AzureDevOpsParser.approvalShape(from: #"{"value":[]}"#.data(using: .utf8)!))
    }
}

final class PullRequestActivityTests: XCTestCase {
    func testLastActivityIsTheNewestUpdateAcrossThreadsAndCommentsIncludingSystemOnes() throws {
        let json = #"""
        {"value":[
          {"id":1,"publishedDate":"2026-10-01T10:00:00Z","lastUpdatedDate":"2026-10-01T10:00:00Z","comments":[{"lastUpdatedDate":"2026-10-02T09:00:00Z","publishedDate":"2026-10-01T10:00:00Z"}]},
          {"id":2,"publishedDate":"2026-10-05T08:30:00Z","lastUpdatedDate":"2026-10-05T08:30:00Z","comments":[{"commentType":"system","publishedDate":"2026-10-05T08:30:00Z"}]},
          {"id":3,"isDeleted":true,"lastUpdatedDate":"2026-10-09T00:00:00Z"}
        ]}
        """#.data(using: .utf8)!
        XCTAssertEqual(try AzureDevOpsParser.lastActivity(from: json), AzureDevOpsParser.date("2026-10-05T08:30:00Z"), "o push (sistema) conta; o apagado não")
        XCTAssertNil(try AzureDevOpsParser.lastActivity(from: #"{"value":[]}"#.data(using: .utf8)!))
    }

    func testActivityFallsBackToCreationAndSortsNewestFirst() {
        func pr(_ n: Int, created: Double, activity: Double?) -> PullRequestSummary {
            var p = PullRequestSummary(provider: .azure, id: "azure:o/p/\(n)", number: n, title: "t", repo: "r", project: "p", sourceBranch: "a", targetBranch: "m", author: "x", isDraft: false,
                                       createdAt: Date(timeIntervalSince1970: created), url: nil)
            p.lastActivityAt = activity.map { Date(timeIntervalSince1970: $0) }
            return p
        }
        let list = [pr(1, created: 300, activity: nil), pr(2, created: 100, activity: 900), pr(3, created: 200, activity: 150)]
        XCTAssertEqual(list[0].activityAt, Date(timeIntervalSince1970: 300))
        XCTAssertEqual(list[2].activityAt, Date(timeIntervalSince1970: 200), "atividade anterior à criação não vale")
        XCTAssertEqual(list.sorted { $0.activityAt > $1.activityAt }.map(\.number), [2, 1, 3])
    }
}

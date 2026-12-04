import XCTest
@testable import Filchr

@MainActor
final class CIAlertTrackerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func run(_ n: Int, _ state: PipelineState, branch: String = "PR #7", pr: Int? = 7, at: Double = 0) -> PipelineRunSummary {
        PipelineRunSummary(provider: .azure, id: "r\(n)", number: "2026.\(n)", definition: "ci", repo: "backend", project: "Acme", branch: branch, pullRequestNumber: pr, state: state,
                           queuedAt: t0.addingTimeInterval(at), finishedAt: t0.addingTimeInterval(at + 60), requestedBy: "eu", requestedById: "me", url: URL(string: "https://x/\(n)"))
    }
    private func pr(_ n: Int = 7, votes: ReviewVotes = ReviewVotes(), conflicts: Bool = false, draft: Bool = false, comments: Int = 0, ciFailed: Bool = false) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/Acme/\(n)", number: n, title: "Título \(n)", repo: "backend", project: "Acme", sourceBranch: "a", targetBranch: "main",
                                   author: "eu", isDraft: draft, createdAt: t0, url: URL(string: "https://x/pr/\(n)"))
        p.votes = votes; p.hasMergeConflicts = conflicts; p.openComments = comments
        if ciFailed { p.checks = [PolicyCheck(name: "build", status: .rejected, isBlocking: true, isExpired: false)] }
        return p
    }
    func snap(prs: [PullRequestSummary] = [], runs: [PipelineRunSummary] = [], approvals: [PendingApproval] = []) -> CISnapshot {
        var s = CISnapshot(); s.myPullRequests = prs; s.myRuns = runs; s.pendingApprovals = approvals; s.fetchedAt = t0; return s
    }
    func ids(_ t: CIAlertTracker, now: Date? = nil) -> [String] { t.visible(now: now ?? t0).map(\.id).sorted() }
    let all = CIAlertSettings()

    func testTheFirstReadingOnlyRecordsWhatWasAlreadyTrueAndNeverAlertsForIt() {
        var t = CIAlertTracker()
        let s = snap(prs: [pr(votes: ReviewVotes(rejected: 1), conflicts: true)], runs: [run(1, .failed)])
        XCTAssertTrue(t.ingest(s, settings: all, now: t0).isEmpty); XCTAssertTrue(ids(t).isEmpty)
        XCTAssertTrue(t.ingest(s, settings: all, now: t0).isEmpty, "a mesma situação, de novo: continua em silêncio")
        XCTAssertTrue(ids(t).isEmpty)
    }

    func testAFailureAfterTheBaselineAlertsOnceAndClearsWhenANewRunPasses() {
        var t = CIAlertTracker()
        t.ingest(snap(runs: [run(1, .succeeded)]), settings: all, now: t0)
        let failed = snap(runs: [run(2, .failed, at: 100), run(1, .succeeded)])
        let raised = t.ingest(failed, settings: all, now: t0)
        XCTAssertEqual(raised.map(\.kind), [.buildFailed]); XCTAssertEqual(ids(t).count, 1)
        XCTAssertTrue(t.ingest(failed, settings: all, now: t0).isEmpty, "mesma falha lida de novo: não repete")
        t.ingest(snap(runs: [run(3, .succeeded, at: 200), run(2, .failed, at: 100)]), settings: all, now: t0)
        XCTAssertTrue(ids(t).isEmpty, "uma execução nova passou: o aviso some")
        XCTAssertEqual(t.ingest(snap(runs: [run(4, .failed, at: 300), run(3, .succeeded, at: 200)]), settings: all, now: t0).count, 1, "falhou de novo: avisa de novo")
    }

    func testAFailedRunThatWasAlreadySupersededNeverAlerts() {
        var t = CIAlertTracker()
        t.ingest(snap(), settings: all, now: t0)
        XCTAssertTrue(t.ingest(snap(runs: [run(2, .succeeded, at: 100), run(1, .failed, at: 0)]), settings: all, now: t0).isEmpty, "só a ÚLTIMA execução do pipeline na branch conta")
    }

    func testViewingAnAreaMarksItsNewsAsSeenButKeepsTheProblems() {
        let d = UserDefaults(suiteName: "ci.seen.\(UUID().uuidString)")!
        let src = CIAlertSource(defaults: d); src.settings = { CIAlertSettings() }; src.now = { self.t0 }
        src.ingest(snap(prs: [pr()], runs: [run(1, .succeeded)]))
        src.ingest(snap(prs: [pr(votes: ReviewVotes(approved: 2), conflicts: true)], runs: [run(1, .succeeded)]))
        XCTAssertEqual(Set(src.visibleAlerts.map(\.kind)), [.conflict])
        src.ingest(snap(prs: [pr(votes: ReviewVotes(approved: 2))], runs: [run(1, .succeeded)]))
        src.ingest(snap(prs: [pr(votes: ReviewVotes(approved: 2), conflicts: true)], runs: [run(1, .succeeded)]))
        src.markAreaSeen(.prs)
        XCTAssertEqual(Set(src.visibleAlerts.map(\.kind)), [.conflict], "conflito é problema: continua até a causa sumir")
        XCTAssertFalse(CIAlert.Kind.buildFailed.isNews); XCTAssertTrue(CIAlert.Kind.ready.isNews)
    }

    func testVotesConflictsAndReadyAfterTheBaseline() {
        var t = CIAlertTracker()
        t.ingest(snap(prs: [pr()], runs: [run(1, .succeeded)]), settings: all, now: t0)
        let r1 = t.ingest(snap(prs: [pr(votes: ReviewVotes(waitingForAuthor: 1))], runs: [run(1, .succeeded)]), settings: all, now: t0)
        XCTAssertEqual(r1.map(\.kind), [.changesRequested]); XCTAssertTrue(r1[0].title.contains("aguarda você"))
        let r2 = t.ingest(snap(prs: [pr(votes: ReviewVotes(rejected: 1), conflicts: true)], runs: [run(1, .succeeded)]), settings: all, now: t0)
        XCTAssertEqual(Set(r2.map(\.kind)), [.conflict], "o PR já tinha aviso de mudança; só o conflito é novo")
        t.ingest(snap(prs: [pr(votes: ReviewVotes(approved: 2))], runs: [run(1, .succeeded)]), settings: all, now: t0)
        XCTAssertEqual(t.visible(now: t0).map(\.kind), [.ready], "mudança e conflito resolvidos: sobra só o aprovado e pronto")
        XCTAssertFalse(t.visible(now: t0)[0].makesSound, "o pronto é silencioso")
        t.ingest(snap(prs: [], runs: [run(1, .succeeded)]), settings: all, now: t0)
        XCTAssertTrue(ids(t).isEmpty, "o PR foi completado: o aviso some")
    }

    func testReadyNeedsAPassingBuildAndNoBlockers() {
        XCTAssertTrue(CIAlertTracker.isReady(pr(votes: ReviewVotes(approved: 1)), runs: []))
        XCTAssertFalse(CIAlertTracker.isReady(pr(votes: ReviewVotes(approved: 1)), runs: [run(1, .failed)]))
        XCTAssertFalse(CIAlertTracker.isReady(pr(votes: ReviewVotes(approved: 1)), runs: [run(1, .running)]))
        XCTAssertFalse(CIAlertTracker.isReady(pr(votes: ReviewVotes(approved: 1), draft: true), runs: []))
        XCTAssertFalse(CIAlertTracker.isReady(pr(votes: ReviewVotes(noVote: 3)), runs: []), "sem aprovação")
        XCTAssertFalse(CIAlertTracker.isReady(pr(votes: ReviewVotes(approved: 1, rejected: 1)), runs: []))
    }

    func testCommentsAlertOnlyWhenTheyGrowAndClearWhenResolved() {
        var t = CIAlertTracker()
        t.ingest(snap(prs: [pr(comments: 3)]), settings: all, now: t0)                              // já havia 3: silêncio
        XCTAssertTrue(ids(t).isEmpty)
        XCTAssertTrue(t.ingest(snap(prs: [pr(comments: 3)]), settings: all, now: t0).isEmpty)
        let up = t.ingest(snap(prs: [pr(comments: 4)]), settings: all, now: t0)
        XCTAssertEqual(up.map(\.kind), [.comments]); XCTAssertTrue(up[0].title.contains("4 conversas abertas"))
        t.ingest(snap(prs: [pr(comments: 2)]), settings: all, now: t0)
        XCTAssertEqual(ids(t).count, 1, "diminuiu mas ainda há conversa aberta: o aviso fica, sem avisar de novo")
        t.ingest(snap(prs: [pr(comments: 0)]), settings: all, now: t0)
        XCTAssertTrue(ids(t).isEmpty, "tudo resolvido")
        XCTAssertEqual(t.ingest(snap(prs: [pr(comments: 1)]), settings: all, now: t0).map(\.kind), [.comments], "uma conversa nova depois de tudo resolvido: avisa de novo")
    }

    func testPendingApprovalsAlertEvenOnTheFirstReadingAndClearWhenGone() {
        var t = CIAlertTracker()
        let a = PendingApproval(id: "azure:o/Acme/approval/1", pipeline: "deploy-prod", project: "Acme", url: URL(string: "https://x/a"), createdAt: t0)
        let raised = t.ingest(snap(approvals: [a]), settings: all, now: t0)
        XCTAssertEqual(raised.map(\.kind), [.approval], "já é algo a fazer: avisa mesmo na primeira leitura")
        XCTAssertEqual(raised[0].state, .needsYou)
        XCTAssertTrue(t.ingest(snap(approvals: [a]), settings: all, now: t0).isEmpty)
        t.ingest(snap(approvals: []), settings: all, now: t0); XCTAssertTrue(ids(t).isEmpty)
    }

    func testAnAlertKeepsItsOriginalTimeAcrossRestartsSoItStillExpiresAfter24Hours() {
        var first = CIAlertTracker()
        first.ingest(snap(prs: [pr()]), settings: all, now: t0)
        let conflict = snap(prs: [pr(conflicts: true)])
        XCTAssertEqual(first.ingest(conflict, settings: all, now: t0).map(\.kind), [.conflict])
        let memory = first.memory(now: t0.addingTimeInterval(3600))
        // o app foi fechado e reaberto 20 h depois: o aviso volta como estava, com a hora de origem
        var second = CIAlertTracker(memory: memory)
        second.ingest(conflict, settings: all, now: t0.addingTimeInterval(20 * 3600))
        XCTAssertEqual(ids(second, now: t0.addingTimeInterval(20 * 3600)).count, 1)
        XCTAssertEqual(ids(second, now: t0.addingTimeInterval(25 * 3600)).count, 0, "passou das 24 h desde o aviso original, não desde o reinício")
    }

    func testDismissHidesUntilTheCauseGoesAwayAndComesBack() {
        var t = CIAlertTracker()
        t.ingest(snap(), settings: all, now: t0)
        let failed = snap(runs: [run(2, .failed, at: 100)])
        let id = t.ingest(failed, settings: all, now: t0)[0].id
        t.dismiss(id); XCTAssertTrue(ids(t).isEmpty)
        XCTAssertTrue(t.ingest(failed, settings: all, now: t0).isEmpty); XCTAssertTrue(ids(t).isEmpty, "dispensado continua dispensado enquanto a causa durar")
        t.ingest(snap(runs: [run(3, .succeeded, at: 200)]), settings: all, now: t0)
        XCTAssertEqual(t.ingest(snap(runs: [run(4, .failed, at: 300), run(3, .succeeded, at: 200)]), settings: all, now: t0).count, 1, "a causa voltou: avisa de novo")
    }

    func testTurnedOffTypesNeverAlertAndAlertsExpire() {
        var off = CIAlertSettings(); off.build = false; off.votes = false
        var t = CIAlertTracker()
        t.ingest(snap(prs: [pr()]), settings: off, now: t0)
        XCTAssertTrue(t.ingest(snap(prs: [pr(votes: ReviewVotes(rejected: 1))], runs: [run(2, .failed)]), settings: off, now: t0).isEmpty)
        var on = CIAlertTracker()
        on.ingest(snap(), settings: all, now: t0)
        on.ingest(snap(runs: [run(2, .failed)]), settings: all, now: t0)
        XCTAssertEqual(on.visible(now: t0.addingTimeInterval(3_600)).count, 1)
        XCTAssertTrue(on.visible(now: t0.addingTimeInterval(CIAlert.lifetime + 3_600)).isEmpty, "depois de 24 h o aviso vence")
    }

    func testTheSourceMapsToTheAlertContractAndPlaysTheSoundOnlyForNewLoudOnes() {
        let src = CIAlertSource()
        var sounds = 0
        src.onRaise = { if $0.makesSound { sounds += 1 } }          // a fonte avisa de todos os novos; o som é só dos que pedem você
        src.now = { self.t0 }
        src.ingest(snap(prs: [pr()]))
        src.ingest(snap(prs: [pr(votes: ReviewVotes(rejected: 1), ciFailed: true)], runs: [run(2, .failed)]))          // o pipeline também falhou, mas ele fica só no app
        XCTAssertEqual(sounds, 2); XCTAssertEqual(src.alerts.count, 2, "o CI do PR e a mudança pedida; o build do pipeline não vira cartão nem toca")
        let build = src.alerts.first { $0.state == .error }!, changes = src.alerts.first { $0.state == .needsYou }!
        XCTAssertEqual(build.module, .ci); XCTAssertEqual(build.type, .error); XCTAssertEqual(build.source, "Azure DevOps")
        XCTAssertEqual(changes.type, .error, "tipo 'erro de CI' do contrato; o estado diz que é 'precisa de você'")
        XCTAssertEqual(build.actions.map(\.id), ["dismiss", "open", "app"], "dispensar, Azure e o app (ADR 2026-11-16)"); XCTAssertNotNil(build.expiresAt)
        src.ingest(snap(prs: [pr(votes: ReviewVotes(approved: 1), ciFailed: true)], runs: [run(2, .failed)]))          // aprovado e pronto? o CI falhou: não
        XCTAssertEqual(sounds, 2)
        var off = CIAlertSettings(); off.build = false
        src.settings = { off }; src.reapply()
        XCTAssertFalse(src.alerts.contains { $0.state == .error }, "desligar um tipo nos Ajustes tira o aviso na hora")
        let live = CIAlertSource()                                          // relógio de verdade: o aviso precisa estar dentro da validade
        live.now = { Date() }; live.ingest(snap(prs: [pr()])); live.ingest(snap(prs: [pr(ciFailed: true)]))
        let reg = ModuleRegistry.standard(store: SessionStore(provider: FakeProvider()), music: .disabled, defaults: ScratchDefaults.make("ci.\(UUID())"), ci: true, ciSource: live)
        XCTAssertEqual(reg.attention(for: .module(ModuleInfo(id: .ci, title: "PRs e CI", symbol: "ci"))), .error, "a aba mostra o ponto de atenção")
    }
}

final class CIParsersForAlertsTests: XCTestCase {
    private let me = AzureDevOpsParser.Me(id: "me-1", name: "Eu")

    func testOpenThreadsCountOnlyActiveTextThreadsFromOthers() throws {
        let json = #"""
        {"value":[
         {"status":"active","comments":[{"commentType":"text","author":{"id":"x"}}]},
         {"status":"pending","comments":[{"commentType":"text","author":{"id":"y"}}]},
         {"status":"fixed","comments":[{"commentType":"text","author":{"id":"x"}}]},
         {"status":"active","comments":[{"commentType":"system","author":{"id":"x"}}]},
         {"status":"active","comments":[{"commentType":"text","author":{"id":"me-1"}}]},
         {"status":"active","isDeleted":true,"comments":[{"commentType":"text","author":{"id":"x"}}]},
         {"status":"active","comments":[]}]}
        """#
        XCTAssertEqual(try AzureDevOpsParser.openThreads(from: Data(json.utf8), me: me), 2, "ativa e pendente de outras pessoas; resolvida, de sistema, minha, apagada e vazia não contam")
    }

    func testApprovalsKeepOnlyPendingOnesAssignedToMeAndFailSafely() throws {
        let json = #"""
        {"value":[
         {"id":"a1","status":"pending","createdOn":"2026-10-03T10:00:00Z","steps":[{"status":"pending","assignedApprover":{"id":"me-1"}}],"pipeline":{"owner":{"name":"deploy-prod","_links":{"web":{"href":"https://x/build/1"}}}}},
         {"id":"a2","status":"pending","steps":[{"status":"pending","assignedApprover":{"id":"outro"}}],"pipeline":{"owner":{"name":"deploy-x"}}},
         {"id":"a3","status":"approved","steps":[{"status":"approved","assignedApprover":{"id":"me-1"}}]},
         {"id":"a4","status":"pending","steps":[]}]}
        """#
        let a = try AzureDevOpsParser.approvals(from: Data(json.utf8), org: "o", project: "Acme", me: me)
        XCTAssertEqual(a.map(\.pipeline), ["deploy-prod"]); XCTAssertEqual(a[0].url?.absoluteString, "https://x/build/1")
        XCTAssertEqual(a[0].id, "azure:o/Acme/approval/a1")
        XCTAssertTrue(try AzureDevOpsParser.approvals(from: Data(#"{"value":[{"unexpected":1}]}"#.utf8), org: "o", project: "p", me: me).isEmpty, "formato inesperado: não aparece, não quebra")
    }
}

@MainActor
final class CIBoardAlertTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    let all = CIAlertSettings()

    private func pr(_ n: Int, myVote: Int? = 0, draft: Bool = false) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/Acme/\(n)", number: n, title: "PR \(n)", repo: "backend", project: "Acme", sourceBranch: "a", targetBranch: "main",
                                   author: "Diego", isDraft: draft, createdAt: t0, url: URL(string: "https://x/pr/\(n)"))
        p.myVote = myVote; return p
    }
    private func item(_ n: Int, mine: Bool = false, prs: [PullRequestSummary] = [], ageHours: Double = 100, state: String = "Code Review") -> WorkItemSummary {
        var w = WorkItemSummary(id: "azure:o/Acme/wi/\(n)", number: n, title: "Item \(n)", type: "Enabler", state: state, project: "Acme", assignedTo: mine ? "Eu" : "Diego",
                                assignedToMe: mine, stateChangedAt: t0.addingTimeInterval(-ageHours * 3_600), url: URL(string: "https://x/wi/\(n)"))
        w.linkedPRs = prs; w.linkedPRCount = prs.count; return w
    }
    private func snap(review: [WorkItemSummary] = [], mine: [WorkItemSummary] = [], withBoard: Bool = true) -> CISnapshot {
        var s = CISnapshot(); s.fetchedAt = t0
        if withBoard { var b = BoardSnapshot(); b.reviewItems = review; b.myItems = mine; b.fetchedAt = t0; s.board = b }
        return s
    }
    private func kinds(_ t: CIAlertTracker) -> [CIAlert.Kind] { t.visible(now: t0).map(\.kind) }

    func testAnItemEnteringReviewAlertsWhenIHaveAPendingPullRequestOrItIsMine() {
        var t = CIAlertTracker()
        t.ingest(snap(), settings: all, now: t0)
        let r = t.ingest(snap(review: [item(1, prs: [pr(10)]), item(2, mine: true), item(3, prs: [pr(11, myVote: 10)]), item(4), item(5, prs: [pr(12, draft: true)])]), settings: all, now: t0)
        XCTAssertEqual(Set(r.map(\.id)), ["ci.item.1.review", "ci.item.2.review"], "item com PR meu pendente ou atribuído a mim; o resto não avisa")
        XCTAssertEqual(r.first { $0.id == "ci.item.1.review" }?.url?.absoluteString, "https://x/pr/10", "com um só PR pendente, o link vai direto ao PR")
        XCTAssertTrue(r.first { $0.id == "ci.item.2.review" }!.detail.contains("atribuído a você"), "mesmo sem PR no meu nome")
        XCTAssertEqual(r.first?.soundKind, .approval, "som suave")
        XCTAssertEqual(CIAlert.Kind.itemInReview.area, .board)
    }

    func testItemsAlreadyInReviewAtStartupStayQuietUnlessTheyEnteredInTheLast24Hours() {
        var t = CIAlertTracker()
        let raised = t.ingest(snap(review: [item(1, prs: [pr(10)], ageHours: 100), item(2, prs: [pr(11)], ageHours: 5), item(3, mine: true, ageHours: 400)]), settings: all, now: t0)
        XCTAssertEqual(raised.map(\.id), ["ci.item.2.review"], "só o que entrou ontem ou hoje (com o Filchr fechado) avisa na abertura")
        XCTAssertTrue(t.ingest(snap(review: [item(1, prs: [pr(10)], ageHours: 100), item(2, prs: [pr(11)], ageHours: 5), item(3, mine: true, ageHours: 400)]), settings: all, now: t0).isEmpty)
    }

    func testWhenThePullRequestIsLinkedLaterTheSameItemAlertsOnceAndClearsWhenIVoteOrItLeaves() {
        var t = CIAlertTracker()
        t.ingest(snap(review: [item(1)]), settings: all, now: t0)                                  // entrou sem PR: ainda não é para mim
        XCTAssertTrue(kinds(t).isEmpty)
        XCTAssertEqual(t.ingest(snap(review: [item(1, prs: [pr(10)])]), settings: all, now: t0).map(\.id), ["ci.item.1.review"], "o PR foi ligado: agora é para mim")
        XCTAssertTrue(t.ingest(snap(review: [item(1, prs: [pr(10)])]), settings: all, now: t0).isEmpty, "não repete")
        t.ingest(snap(review: [item(1, prs: [pr(10, myVote: 10)])]), settings: all, now: t0)
        XCTAssertTrue(kinds(t).isEmpty, "eu já votei: some")
        t.ingest(snap(review: [item(1, prs: [pr(10)])]), settings: all, now: t0)
        t.ingest(snap(review: []), settings: all, now: t0)
        XCTAssertTrue(kinds(t).isEmpty, "o item saiu de Code Review: some")
    }

    func testNewItemsInMyNameAreSilentAndOnlyAfterTheBaseline() {
        var t = CIAlertTracker()
        t.ingest(snap(mine: [item(7, mine: true, state: "Em análise")]), settings: all, now: t0)
        XCTAssertTrue(kinds(t).isEmpty, "o que já era meu na primeira leitura não avisa")
        let r = t.ingest(snap(mine: [item(7, mine: true, state: "Em análise"), item(8, mine: true, state: "New")]), settings: all, now: t0)
        XCTAssertEqual(r.map(\.kind), [.newItem]); XCTAssertFalse(r[0].makesSound, "silencioso")
        XCTAssertEqual(kinds(t), [.newItem])
        t.ingest(snap(mine: [item(7, mine: true, state: "Em análise")]), settings: all, now: t0)
        XCTAssertTrue(kinds(t).isEmpty, "o item saiu do meu nome: some")
    }

    func testAFailedBoardReadingKeepsWhatWasAlreadyAlertingAndALateFirstBoardIsABaseline() {
        var t = CIAlertTracker()
        t.ingest(snap(withBoard: false), settings: all, now: t0)                                    // o board falhou na primeira leitura
        XCTAssertTrue(t.ingest(snap(review: [item(1, prs: [pr(10)], ageHours: 100)]), settings: all, now: t0).isEmpty, "o primeiro board que chega é linha de base")
        t.ingest(snap(review: [item(1, prs: [pr(10)]), item(2, mine: true)]), settings: all, now: t0)
        XCTAssertEqual(kinds(t), [.itemInReview])
        t.ingest(snap(withBoard: false), settings: all, now: t0)
        XCTAssertEqual(kinds(t), [.itemInReview], "a leitura do board falhou: o aviso continua")
    }

    func testTurningTheBoardAlertsOffAndTheAreaOfEachKind() {
        var off = CIAlertSettings(); off.itemInReview = false; off.newItem = false
        var t = CIAlertTracker()
        t.ingest(snap(), settings: off, now: t0)
        XCTAssertTrue(t.ingest(snap(review: [item(1, prs: [pr(10)])], mine: [item(8, mine: true)]), settings: off, now: t0).isEmpty)
        XCTAssertEqual([CIAlert.Kind.buildFailed, .approval].map(\.area), [.pipelines, .pipelines])
        XCTAssertEqual([CIAlert.Kind.changesRequested, .conflict, .ready, .comments].map(\.area), [.prs, .prs, .prs, .prs])
        var s = LayoutSettings(); s.ciAlertItemInReview = false
        XCTAssertFalse(CIAlertSettings(s).itemInReview); XCTAssertTrue(CIAlertSettings(LayoutSettings()).newItem)
    }
}

extension CIAlertTrackerTests {
    func testMemoryFailureWhileAppWasClosedStillAlertsAfterRestart() {
        var first = CIAlertTracker()
        first.ingest(snap(runs: [run(1, .succeeded)]), settings: all, now: t0)
        var second = CIAlertTracker(memory: first.memory(now: t0))
        XCTAssertEqual(second.ingest(snap(runs: [run(2, .failed, at: 100), run(1, .succeeded)]), settings: all, now: t0).map(\.kind), [.buildFailed])
    }

    func testMemoryKnownFailureStaysQuietAfterRestartButActiveOneStaysVisible() {
        var first = CIAlertTracker()
        first.ingest(snap(runs: [run(1, .failed)]), settings: all, now: t0)                                     // linha de base: silencioso
        var quiet = CIAlertTracker(memory: first.memory(now: t0))
        XCTAssertTrue(quiet.ingest(snap(runs: [run(1, .failed)]), settings: all, now: t0).isEmpty); XCTAssertTrue(ids(quiet).isEmpty)

        var live = CIAlertTracker()
        live.ingest(snap(runs: [run(1, .succeeded)]), settings: all, now: t0)
        live.ingest(snap(runs: [run(2, .failed, at: 100)]), settings: all, now: t0)                              // avisou
        var again = CIAlertTracker(memory: live.memory(now: t0))
        XCTAssertTrue(again.ingest(snap(runs: [run(2, .failed, at: 100)]), settings: all, now: t0).isEmpty, "sem som de novo")
        XCTAssertEqual(ids(again).count, 1, "mas continua à vista")
    }

    func testMemoryKeepsDismissalAndExpires() {
        var live = CIAlertTracker()
        live.ingest(snap(runs: [run(1, .succeeded)]), settings: all, now: t0)
        live.ingest(snap(runs: [run(2, .failed, at: 100)]), settings: all, now: t0)
        live.dismiss(live.visible(now: t0)[0].id)
        var again = CIAlertTracker(memory: live.memory(now: t0))
        again.ingest(snap(runs: [run(2, .failed, at: 100)]), settings: all, now: t0)
        XCTAssertTrue(ids(again).isEmpty)
        let d = UserDefaults(suiteName: "m-\(UUID().uuidString)")!
        CIAlertMemory(savedAt: Date().addingTimeInterval(-8 * 86_400)).save(to: d); XCTAssertNil(CIAlertMemory.load(from: d))
        CIAlertMemory().save(to: d); XCTAssertNotNil(CIAlertMemory.load(from: d))
    }
}

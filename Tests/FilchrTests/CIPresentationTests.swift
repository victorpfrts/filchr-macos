import XCTest
@testable import Filchr

@MainActor
final class CIPresentationTests: XCTestCase {
    private func pr(votes: ReviewVotes = ReviewVotes(), draft: Bool = false, conflicts: Bool = false, required: Bool = false, created: Date = Date(timeIntervalSince1970: 0)) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "x", number: 1, title: "t", repo: "r", project: "p", sourceBranch: "a", targetBranch: "main",
                                   author: "A", isDraft: draft, createdAt: created, url: nil)
        p.votes = votes; p.hasMergeConflicts = conflicts; p.iAmRequired = required
        return p
    }

    func testMyPullRequestBadgeGoesFromMostToLeastUrgent() {
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(approved: 2, rejected: 1), conflicts: true)), CIBadge(text: "rejeitado", tone: .bad))
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(approved: 2), conflicts: true)).text, "conflito")
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(approved: 1, waitingForAuthor: 1))), CIBadge(text: "aguarda você", tone: .warn))
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(approved: 1), draft: true)).text, "rascunho")
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(approved: 1))), CIBadge(text: "1 aprovado", tone: .ok))
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(approved: 3))).text, "3 aprovados")
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(votes: ReviewVotes(noVote: 2))), CIBadge(text: "em revisão", tone: .neutral))
    }

    func testReviewBadgeAndAge() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(CIPresentation.reviewBadge(pr(required: true), now: now).text, "obrigatório")
        XCTAssertEqual(CIPresentation.reviewBadge(pr(created: now.addingTimeInterval(-3_600)), now: now), CIBadge(text: "novo", tone: .neutral))          // azul é só estado: "novo" é neutro
        XCTAssertEqual(CIPresentation.reviewBadge(pr(created: now.addingTimeInterval(-3 * 86_400)), now: now).text, "há 3 d")
        XCTAssertEqual(CIPresentation.age(now.addingTimeInterval(-30), now: now), "agora")
        XCTAssertEqual(CIPresentation.age(now.addingTimeInterval(-12 * 60), now: now), "há 12 min")
        XCTAssertEqual(CIPresentation.age(now.addingTimeInterval(-5 * 3_600), now: now), "há 5 h")
        XCTAssertEqual(CIPresentation.age(now.addingTimeInterval(60), now: now), "agora", "relógio adiantado não vira idade negativa")
    }

    func testRunTones() {
        XCTAssertEqual([PipelineState.failed, .partial, .succeeded, .running, .queued, .canceled].map(CIPresentation.runTone), [.bad, .warn, .ok, .info, .info, .neutral])
    }

    func testOrganizationFromAzConfigAndUrls() {
        XCTAssertEqual(CIPresentation.organization(fromAzConfig: "[defaults]\norganization = https://dev.azure.com/minha-org\n\nUse git alias = No"), "minha-org")
        XCTAssertEqual(CIPresentation.organization(fromAzConfig: "organization = https://minha-org.visualstudio.com/"), "minha-org")
        XCTAssertNil(CIPresentation.organization(fromAzConfig: "[defaults]\n"))
        XCTAssertEqual(CIPresentation.organization(fromURL: "https://dev.azure.com/outra/"), "outra")
        XCTAssertNil(CIPresentation.organization(fromURL: "minha-org"), "só o nome não é um endereço: quem chama usa o texto como está")
        XCTAssertNil(CIPresentation.organization(fromURL: "https://github.com/x"))
    }

    func testTheCITabIsRegisteredRoutedAndSizedLikeTheOthers() {
        let name = "filchr.tests.\(UUID().uuidString)"
        let d = ScratchDefaults.make(name); defer { d.removePersistentDomain(forName: name) }
        let r = ModuleRegistry.standard(store: SessionStore(provider: FakeProvider()), music: .disabled, defaults: d, notes: true, projects: true, ci: true)
        XCTAssertTrue(r.isEnabled(.ci)); XCTAssertEqual(r.tabs.compactMap(\.target).contains(.ci), true)
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ci-\(UUID().uuidString)")))
        s.choice = .ci
        XCTAssertTrue(s.showsCI()); XCTAssertFalse(s.showsNotes(sessionsEmpty: true, hasMusic: false), "a aba CI não vira Notas")
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: r, shell: s, sessionsEmpty: true)
        XCTAssertTrue(extras.ci); XCTAssertTrue(extras.tabs)
        let size = NotchLayout().size(.expanded, notch: NotchMetrics(width: 190, height: 32), sessions: [], extras: extras)
        XCTAssertEqual(size.height, 32 + NotchLayout.listGap + NotchLayout.tabBar + NotchLayout.listGap + NotchLayout.ciPanel + (NotchLayout.edge - 2))
        s.validateChoice(available: [.projects]); XCTAssertEqual(s.choice, .auto, "módulo desligado: a escolha volta ao automático")
    }

    func testCISettingsDefaultsAndOldFilesKeepThem() throws {
        XCTAssertTrue(LayoutSettings().ciEnabled); XCTAssertEqual(LayoutSettings().ciAzureOrg, "")
        let old = try JSONDecoder().decode(LayoutSettings.self, from: Data("{}".utf8)); XCTAssertTrue(old.ciEnabled)
        var s = LayoutSettings(); s.ciAzureOrg = "minha-org"; s.ciEnabled = false
        let back = try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.ciAzureOrg, "minha-org"); XCTAssertFalse(back.ciEnabled)
    }
}

@MainActor
final class CIBoardPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 5_000_000)
    private func pr(_ n: Int, vote: Int? = 0, author: Bool = false, draft: Bool = false) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/J/\(n)", number: n, title: "PR \(n)", repo: "backend", project: "J", sourceBranch: "a", targetBranch: "main", author: "Diego", isDraft: draft, createdAt: now, url: nil)
        p.myVote = vote; p.authorIsMe = author; return p
    }
    private func item(_ n: Int, state: String = "Code Review", mine: Bool = false, days: Int = 1, prs: [PullRequestSummary] = [], count: Int? = nil) -> WorkItemSummary {
        var w = WorkItemSummary(id: "azure:o/J/wi/\(n)", number: n, title: "Item \(n)", type: "Enabler", state: state, project: "J", assignedTo: "Diego", assignedToMe: mine,
                                stateChangedAt: now.addingTimeInterval(-Double(days) * 86_400), url: nil)
        w.linkedPRs = prs; w.linkedPRCount = count ?? prs.count; return w
    }
    private func run(_ n: Int, _ s: PipelineState, def: String = "ci", branch: String = "PR #1", at: Double) -> PipelineRunSummary {
        PipelineRunSummary(provider: .azure, id: "r\(n)", number: "\(n)", definition: def, repo: "backend", project: "J", branch: branch, pullRequestNumber: branch.hasPrefix("PR") ? 1 : nil,
                           state: s, queuedAt: now.addingTimeInterval(at), finishedAt: nil, requestedBy: "eu", requestedById: "me", url: nil)
    }

    func testStaleLevelToneAndItemBadgePriority() {
        let cfg = BoardSettings()                   // parado a partir de 2 d, crítico a partir de 7 d
        XCTAssertEqual([0, 1, 2, 6, 7, 40].map { CIPresentation.staleTone(CIPresentation.staleLevel(item($0 + 100, days: $0), now: now, settings: cfg)) }, [.neutral, .neutral, .warn, .warn, .bad, .bad])
        XCTAssertNil(CIPresentation.itemBadge(item(1, mine: true, prs: [pr(1, vote: 10)]), now: now), "posse não tem selo: o realce da linha já diz")
        XCTAssertEqual(CIPresentation.itemBadge(item(2, prs: [pr(1)]), now: now), CIBadge(text: "você revisa", tone: .warn))
        XCTAssertEqual(CIPresentation.itemBadge(item(3, prs: [], count: 0), now: now)?.text, "sem PR", "em revisão e sem PR")
        XCTAssertNil(CIPresentation.itemBadge(item(7, state: "Em desenvolvimento", prs: [], count: 0), now: now), "fora da revisão, não ter PR é normal")
        XCTAssertEqual(CIPresentation.itemBadge(item(4, days: 30, prs: [pr(1, vote: 10)]), now: now), CIBadge(text: "crítico", tone: .bad))
        XCTAssertEqual(CIPresentation.itemBadge(item(8, days: 3, prs: [pr(1, vote: 10)]), now: now), CIBadge(text: "parado", tone: .warn))
        XCTAssertNil(CIPresentation.itemBadge(item(5, days: 1, prs: [pr(1, vote: 10)]), now: now), "nada a dizer")
        var loose = BoardSettings(); loose.staleDays = 5; loose.criticalDays = 10
        XCTAssertNil(CIPresentation.itemBadge(item(9, days: 3, prs: [pr(1, vote: 10)]), now: now, settings: loose), "os limites vêm dos Ajustes")
        XCTAssertEqual(item(6, days: 3).daysInState(now: now), 3)
    }

    func testLinkedPullRequestLine() {
        XCTAssertEqual(CIPresentation.linkedPullRequestLine(pr(1), build: run(1, .failed, at: 0)), "Diego · espera você · build falhou")
        XCTAssertEqual(CIPresentation.linkedPullRequestLine(pr(1, vote: 10), build: nil), "Diego · você aprovou")
        XCTAssertEqual(CIPresentation.linkedPullRequestLine(pr(1, vote: nil, author: true), build: nil), "Diego · seu PR")
    }

    func testLatestRunsKeepOnlyTheNewestPerPipelineAndBranch() {
        let runs = [run(1, .failed, at: 0), run(2, .succeeded, at: 100), run(3, .running, def: "outro", at: 50), run(4, .failed, branch: "main", at: 10)]
        let latest = CIPresentation.latestRuns(runs)
        XCTAssertEqual(latest.map(\.number), ["2", "3", "4"], "a falha antiga do mesmo pipeline/PR foi superada")
    }

    func testReviewListsComeFromTheBoardWithTheRestAsOtherRequests() {
        var snap = CISnapshot()
        snap.reviewRequests = [pr(10), pr(11), pr(12), pr(13, vote: 10)]
        XCTAssertEqual(CIPresentation.reviewLists(snap).primary.map(\.number), [10, 11, 12], "sem board: a lista de revisores de antes")
        var board = BoardSnapshot()
        board.reviewItems = [item(1, days: 10, prs: [pr(11)]), item(2, days: 2, prs: [pr(10), pr(99, vote: 10)])]
        snap.board = board
        let l = CIPresentation.reviewLists(snap)
        XCTAssertEqual(l.primary.map(\.number), [10, 11], "ligados a itens em revisão e esperando meu voto, o item mais novo primeiro")
        XCTAssertEqual(l.others.map(\.number), [12], "os demais pedidos ficam recolhidos")
    }

    func testBoardSettingsAndAreasAreWiredToThePreferences() {
        var s = LayoutSettings(); s.ciResolvedStates = "Resolvido, Aguardando teste"
        XCTAssertEqual(BoardSettings(s).resolvedStates, ["Resolvido", "Aguardando teste"])
        XCTAssertEqual(CIArea.allCases.map(\.title), ["Board", "PRs", "Pipelines"], "a ordem pedida: Board, PRs, Pipelines")
        let store = CIStore(fetch: { _ in CISnapshot() })
        XCTAssertEqual(store.area, .board, "abre no Board"); store.area = .pipelines; XCTAssertEqual(store.area, .pipelines)
    }
}

@MainActor
final class CIActorsTests: XCTestCase {
    func testActorsMergeAssigneeAuthorsAndReviewersWithMeFirst() {
        var p1 = PullRequestSummary(provider: .azure, id: "a", number: 3640, title: "t", repo: "backend", project: "J", sourceBranch: "a", targetBranch: "main", author: "Diego", isDraft: false, createdAt: .now, url: nil)
        p1.reviewers = [Reviewer(name: "Ana", vote: 10, isMe: false, isRequired: false), Reviewer(name: "Victor", vote: 0, isMe: true, isRequired: false), Reviewer(name: "Bruno", vote: -5, isMe: false, isRequired: false)]
        var p2 = PullRequestSummary(provider: .azure, id: "b", number: 3641, title: "t", repo: "shell", project: "J", sourceBranch: "a", targetBranch: "main", author: "Fernanda", isDraft: false, createdAt: .now, url: nil)
        p2.reviewers = [Reviewer(name: "Victor", vote: 10, isMe: true, isRequired: false)]
        var item = WorkItemSummary(id: "i", number: 1, title: "t", type: "Enabler", state: "Code Review", project: "J", assignedTo: "Diego", assignedToMe: false, stateChangedAt: .now, url: nil)
        item.linkedPRs = [p1, p2]
        let a = CIPresentation.actors(of: item)
        XCTAssertEqual(a.map(\.name), ["Victor", "Diego", "Ana", "Bruno", "Fernanda"], "eu primeiro; depois quem tem mais papéis")
        XCTAssertEqual(a[0].roles, ["pendente no #3640", "aprovou o #3641"])
        XCTAssertEqual(a[1].roles, ["responsável", "autor do #3640"])
        XCTAssertEqual(a.first { $0.name == "Bruno" }?.roles, ["pediu mudanças no #3640"])
        XCTAssertEqual(Reviewer(name: "x", vote: -10, isMe: false, isRequired: false).label, "rejeitou")
    }

    func testReviewersAreParsedFromThePullRequestExcludingGroups() throws {
        let json = #"{"value":[{"pullRequestId":1,"repository":{"id":"r","name":"b","project":{"name":"J"}},"reviewers":[{"id":"me-1","displayName":"Victor","vote":0,"isRequired":true},{"id":"g","displayName":"[J]\\Equipe","vote":0,"isContainer":true},{"id":"x","displayName":"Ana","vote":10}]}]}"#
        let pr = try AzureDevOpsParser.pullRequests(from: Data(json.utf8), org: "o", me: AzureDevOpsParser.Me(id: "me-1", name: "Victor"))[0]
        XCTAssertEqual(pr.reviewers.map(\.name), ["Victor", "Ana"], "o grupo de revisores não é uma pessoa")
        XCTAssertTrue(pr.reviewers[0].isMe); XCTAssertTrue(pr.reviewers[0].isRequired)
    }
}

@MainActor
final class CIChecksTests: XCTestCase {
    private func evaluation(_ type: String, _ status: String, blocking: Bool = true, expired: Bool = false, build: String = "") -> String {
        #"{"status":"\#(status)","configuration":{"isBlocking":\#(blocking),"isEnabled":true,"type":{"displayName":"\#(type)"}},"context":{"isExpired":\#(expired),"buildDefinitionName":"\#(build)"}}"#
    }
    private func parse(_ items: [String]) throws -> [PolicyCheck] {
        try AzureDevOpsParser.checks(from: Data(#"{"value":[\#(items.joined(separator: ","))]}"#.utf8))
    }
    private func pr(_ checks: [PolicyCheck], approved: Int = 1) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/J/1", number: 1, title: "t", repo: "r", project: "J", sourceBranch: "a", targetBranch: "main", author: "eu", isDraft: false, createdAt: .now, url: nil)
        p.checks = checks; p.votes.approved = approved; return p
    }

    func testOnlyBuildAndStatusPoliciesAreChecks() throws {
        let c = try parse([evaluation("Minimum number of reviewers", "approved"), evaluation("Work item linking", "approved"), evaluation("Require a merge strategy", "rejected"),
                           evaluation("Build", "queued", expired: true, build: "map (pr)"), evaluation("Status", "approved", blocking: false), evaluation("Comment requirements", "rejected")])
        XCTAssertEqual(c.map(\.name), ["map (pr)", "Status"], "revisores, itens, conversas e estratégia de merge não são checks (o Azure os mostra em outro lugar)")
        XCTAssertEqual(c[0], PolicyCheck(name: "map (pr)", status: .queued, isBlocking: true, isExpired: true))
        XCTAssertFalse(c[1].isBlocking)
    }

    func testChecksStatePriorityAndWhichCheckBlocks() {
        func chk(_ s: PolicyCheck.Status, blocking: Bool = true, expired: Bool = false) -> PolicyCheck { PolicyCheck(name: "ci", status: s, isBlocking: blocking, isExpired: expired) }
        XCTAssertEqual(pr([]).checksState, .none)
        XCTAssertEqual(pr([chk(.approved)]).checksState, .passed)
        XCTAssertEqual(pr([chk(.queued)]).checksState, .pending); XCTAssertEqual(pr([chk(.running)]).checksState, .pending)
        XCTAssertEqual(pr([chk(.queued, expired: true)]).checksState, .expired)
        XCTAssertEqual(pr([chk(.rejected), chk(.queued, expired: true)]).checksState, .failed, "falhou vence expirou")
        XCTAssertEqual(pr([chk(.rejected, blocking: false)]).checksState, .none, "check opcional falhando não bloqueia")
        XCTAssertEqual(pr([chk(.notApplicable)]).checksState, .none)
        XCTAssertEqual(pr([chk(.queued, expired: true)]).blockingCheck?.isExpired, true)
    }

    func testAnApprovedPullRequestWithAFailingOrExpiredCIIsNotGreen() {
        let expired = [PolicyCheck(name: "map (pr)", status: .queued, isBlocking: true, isExpired: true)]
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr(expired)), CIBadge(text: "CI expirou", tone: .bad), "o caso do #3606: aprovado, mas a CI expirou")
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr([PolicyCheck(name: "ci", status: .rejected, isBlocking: true, isExpired: false)])), CIBadge(text: "CI falhou", tone: .bad))
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr([PolicyCheck(name: "ci", status: .running, isBlocking: true, isExpired: false)])), CIBadge(text: "CI rodando", tone: .info))
        XCTAssertEqual(CIPresentation.myPullRequestBadge(pr([PolicyCheck(name: "ci", status: .approved, isBlocking: true, isExpired: false)])), CIBadge(text: "1 aprovado", tone: .ok))
        XCTAssertFalse(CIAlertTracker.isReady(pr(expired), runs: []), "não está pronto: o merge está bloqueado")
        XCTAssertTrue(CIAlertTracker.isReady(pr([PolicyCheck(name: "ci", status: .approved, isBlocking: true, isExpired: false)]), runs: []))
    }

    func testACheckThatBreaksAfterTheBaselineAlertsOnceAndClearsWhenItPasses() {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        func snap(_ checks: [PolicyCheck]) -> CISnapshot { var s = CISnapshot(); s.fetchedAt = t0; s.myPullRequests = [pr(checks)]; return s }
        let ok = [PolicyCheck(name: "ci", status: .approved, isBlocking: true, isExpired: false)]
        let expired = [PolicyCheck(name: "ci", status: .queued, isBlocking: true, isExpired: true)]
        var t = CIAlertTracker()
        t.ingest(snap(ok), settings: CIAlertSettings(), now: t0)
        let r = t.ingest(snap(expired), settings: CIAlertSettings(), now: t0)
        XCTAssertEqual(r.map(\.kind), [.checkFailed]); XCTAssertTrue(r[0].title.contains("expirou")); XCTAssertEqual(r[0].state, .error)
        XCTAssertEqual(CIAlert.Kind.checkFailed.area, .prs)
        XCTAssertTrue(t.ingest(snap(expired), settings: CIAlertSettings(), now: t0).isEmpty)
        t.ingest(snap(ok), settings: CIAlertSettings(), now: t0)
        XCTAssertTrue(t.visible(now: t0).filter { $0.kind == .checkFailed }.isEmpty, "a CI passou: o aviso some")
        var off = CIAlertSettings(); off.build = false
        var t2 = CIAlertTracker(); t2.ingest(snap(ok), settings: off, now: t0)
        XCTAssertTrue(t2.ingest(snap(expired), settings: off, now: t0).isEmpty, "o interruptor de build também cobre a CI do PR")
    }
}

@MainActor
final class TabSelectionTests: XCTestCase {
    func testExactlyOneTabIsSelectedForEveryChoice() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ts-\(UUID().uuidString)")))
        let tabs: [TabTarget] = [.view(.claude), .view(.spotify), .notes, .projects, .ci]
        for choice in [ShellState.Choice.auto, .notes, .projects, .views, .ci] {
            s.choice = choice
            for mode in [ViewMode.claude, .spotify] {
                let on = tabs.filter { s.isTabSelected($0, sessionsEmpty: false, hasMusic: true, effectiveMode: mode) }
                XCTAssertLessThanOrEqual(on.count, 2, "\(choice) \(mode): \(on)")
                let views = on.filter { if case .view = $0 { return true }; return false }
                let screens = on.filter { if case .view = $0 { return false }; return true }
                XCTAssertFalse(!views.isEmpty && !screens.isEmpty, "uma aba com tela própria (\(choice)) não pode dividir o destaque com uma visão de agentes/música: \(on)")
            }
        }
        s.choice = .ci
        XCTAssertFalse(s.isTabSelected(.view(.spotify), sessionsEmpty: false, hasMusic: true, effectiveMode: .spotify), "o caso do relato: Repos aberto e Música ainda marcada")
        XCTAssertTrue(s.isTabSelected(.ci, sessionsEmpty: false, hasMusic: true, effectiveMode: .spotify))
    }
}

@MainActor
final class PipelineViewTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 7_000_000)
    private func run(_ n: Int, _ s: PipelineState, pr: Int?, def: String = "ci", hoursAgo: Double, number: String? = nil) -> PipelineRunSummary {
        PipelineRunSummary(provider: .azure, id: "azure:o/J/build/\(n)", number: number ?? "\(n)", definition: def, repo: "backend", project: "J", branch: pr.map { "PR #\($0)" } ?? "main", pullRequestNumber: pr,
                           state: s, queuedAt: now.addingTimeInterval(-hoursAgo * 3_600), finishedAt: now.addingTimeInterval(-hoursAgo * 3_600 + 60), requestedBy: "eu", requestedById: "me", url: nil)
    }
    private func openPR(_ n: Int) -> PullRequestSummary {
        PullRequestSummary(provider: .azure, id: "azure:o/J/\(n)", number: n, title: "t", repo: "r", project: "J", sourceBranch: "a", targetBranch: "main", author: "eu", isDraft: false, createdAt: now, url: nil)
    }

    func testOnlyWhatNeedsAttentionAndRecentOKsOfOpenPullRequestsAreShown() {
        var snap = CISnapshot(); snap.myPullRequests = [openPR(1), openPR(2), openPR(3)]
        snap.myRuns = [
            run(1, .failed, pr: 1, hoursAgo: 80),                    // falha antiga mas ainda é a última daquele PR: continua pedindo atenção
            run(2, .succeeded, pr: 2, hoursAgo: 2),                  // OK recente de PR aberto
            run(3, .succeeded, pr: 3, hoursAgo: 50),                 // OK de 2 dias: oculto
            run(4, .succeeded, pr: 99, hoursAgo: 1),                 // PR já fechado: oculto mesmo sendo recente
            run(5, .running, pr: 2, def: "outro", hoursAgo: 0.1),
            run(6, .failed, pr: 77, hoursAgo: 1),                    // falha de PR fechado: oculta
            run(7, .succeeded, pr: nil, hoursAgo: 3),                // main, OK recente
            run(8, .partial, pr: nil, def: "nightly", hoursAgo: 30)]
        let v = CIPresentation.pipelineView(snap, now: now)
        XCTAssertEqual(v.attention.map(\.id.description).map { $0.split(separator: "/").last.map(String.init) ?? "" }, ["1", "8", "5"], "falhou, depois com avisos, depois rodando")
        XCTAssertEqual(v.recentOK.map(\.shortLabel), ["#2", "#7"].sorted { a, b in v.recentOK.map(\.shortLabel).firstIndex(of: a)! < v.recentOK.map(\.shortLabel).firstIndex(of: b)! })
        XCTAssertEqual(Set(v.recentOK.map(\.shortLabel)), ["#2", "#7"])
        XCTAssertEqual(v.hidden, 3, "OK de 2 dias, PR fechado com OK e PR fechado com falha")
        let wide = CIPresentation.pipelineView(snap, now: now, okWindow: 72 * 3_600)
        XCTAssertEqual(Set(wide.recentOK.map(\.shortLabel)), ["#2", "#3", "#7"], "com 72 h, o OK de 2 dias volta")
    }

    func testTheRunLabelIsShortEvenWhenTheBuildNumberIsTheLongPipelineTemplate() {
        XCTAssertEqual(run(12147, .succeeded, pr: 1, hoursAgo: 1, number: "12147 [0.1.0.2026 at 16h12m]").shortLabel, "#12147")
        let noID = PipelineRunSummary(provider: .azure, id: "x", number: "20261003.4 build", definition: "d", repo: "r", project: "p", branch: "main", pullRequestNumber: nil, state: .succeeded,
                                      queuedAt: now, finishedAt: nil, requestedBy: "", requestedById: "", url: nil)
        XCTAssertEqual(noID.shortLabel, "#20261003", "sem o id numérico: os dígitos do começo")
        XCTAssertEqual(LayoutSettings().ciRunsOkHours, 24)
        var s = LayoutSettings(); s.ciRunsOkHours = 99_999
        XCTAssertEqual(s.clamped().ciRunsOkHours, 720)
    }
}

@MainActor
final class RepoPolishTests: XCTestCase {
    private func ciAlert() -> Alert {
        Alert(id: "ci.x", module: .ci, type: .error, state: .error, source: "Azure DevOps", title: "Build falhou", detail: "d",
              actions: [AlertAction(id: "open", title: "Abrir"), AlertAction(id: "dismiss", title: "Dispensar", role: .dismiss)], ref: "ci.x",
              wing: WingSummary(glyph: "xmark.octagon"), since: .now)
    }

    func testTheCIAlertShowsAsACardOnTheClosedPillForAWhileAndThenOnlyTheWing() {
        let store = SessionStore(provider: FakeProvider())
        store.externalAlertPill = true
        XCTAssertEqual(store.mode, .extended)
        store.showCICard(ciAlert())
        XCTAssertEqual(store.mode, .mini, "o cartão abre a pílula fechada"); XCTAssertEqual(store.activeCICard?.id, "ci.x")
        store.hideCICard(); XCTAssertEqual(store.mode, .extended)
        store.showCICard(ciAlert(), now: Date().addingTimeInterval(-3_600))      // já passou do tempo do cartão
        XCTAssertNil(store.activeCICard); XCTAssertEqual(store.mode, .extended, "passou o tempo: só a asa")
        XCTAssertEqual(SessionStore.ciCardSeconds, 30)
    }

    func testTheEmbeddedConversationSitsOnTheTerminalBackground() {
        XCTAssertEqual(ConversationView.logBackground(embedded: true), .clear, "na tela cheia: o fundo do tema do terminal (pintado pela pílula)")
        XCTAssertEqual(ConversationView.logBackground(embedded: false), .clear, "na pílula aberta também")
    }
}

@MainActor
final class ProjectBadgesTests: XCTestCase {
    func testRemoteAddressesOfAzureDevOpsAndGitHub() {
        XCTAssertEqual(GitRemote.parse("https://dev.azure.com/acme-org/Acme/_git/acme-backend"), GitRemote.Parsed(host: "dev.azure.com", org: "acme-org", project: "Acme", repo: "acme-backend"))
        XCTAssertEqual(GitRemote.parse("https://acme-org@dev.azure.com/acme-org/Acme/_git/acme-os-app-map")?.repo, "acme-os-app-map", "com usuário no endereço")
        XCTAssertEqual(GitRemote.parse("git@ssh.dev.azure.com:v3/acme-org/Acme/acme-backend")?.repo, "acme-backend")
        XCTAssertEqual(GitRemote.parse("https://acme-org.visualstudio.com/Acme/_git/acme-backend")?.org, "acme-org")
        XCTAssertEqual(GitRemote.parse("https://dev.azure.com/o/Plano%20Legal/_git/repo%20x")?.repo, "repo x", "nome com espaço vem escapado")
        XCTAssertEqual(GitRemote.parse("https://github.com/dono/repo.git"), GitRemote.Parsed(host: "github.com", org: "dono", project: nil, repo: "repo"))
        XCTAssertEqual(GitRemote.parse("git@github.com:dono/repo.git")?.repo, "repo")
        XCTAssertNil(GitRemote.parse("https://gitlab.com/x/y")); XCTAssertNil(GitRemote.parse("não é endereço"))
    }

    func testOriginIsPreferredAndTheFirstRemoteIsTheFallback() {
        let both = "[core]\n\tbare = false\n[remote \"upstream\"]\n\turl = https://dev.azure.com/o/P/_git/outro\n[remote \"origin\"]\n\turl = https://dev.azure.com/o/P/_git/meu\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n[branch \"main\"]\n\tremote = origin\n"
        XCTAssertEqual(GitRemote.originURL(in: both), "https://dev.azure.com/o/P/_git/meu")
        XCTAssertEqual(GitRemote.originURL(in: "[remote \"upstream\"]\n\turl = https://dev.azure.com/o/P/_git/so\n"), "https://dev.azure.com/o/P/_git/so")
        XCTAssertNil(GitRemote.originURL(in: "[core]\n\tbare = false\n"))
    }

    func testTheRepositoryNameIsReadFromTheFolderIncludingAWorktree() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("rm-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let main = root.appendingPathComponent("main"), wt = root.appendingPathComponent("wt")
        try fm.createDirectory(at: main.appendingPathComponent(".git/worktrees/wt"), withIntermediateDirectories: true)
        try fm.createDirectory(at: wt, withIntermediateDirectories: true)
        try "[remote \"origin\"]\n\turl = https://dev.azure.com/o/P/_git/acme-backend\n".write(to: main.appendingPathComponent(".git/config"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: main.appendingPathComponent(".git/worktrees/wt/commondir"), atomically: true, encoding: .utf8)
        try "gitdir: \(main.path)/.git/worktrees/wt\n".write(to: wt.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitRemote.repoName(of: main), "acme-backend")
        XCTAssertEqual(GitRemote.repoName(of: wt), "acme-backend", "um worktree guarda o config no repositório comum")
        XCTAssertEqual(Project.load(main.path).remoteRepo, "acme-backend", "o catálogo já traz o nome do repositório")
        XCTAssertNil(GitRemote.repoName(of: root), "pasta sem git")
    }

    func testProjectBadgesSummarizeMyPullRequestsAndReviewsPerRepository() {
        func pr(_ n: Int, repo: String, votes: ReviewVotes = ReviewVotes(), myVote: Int? = nil, checks: [PolicyCheck] = []) -> PullRequestSummary {
            var p = PullRequestSummary(provider: .azure, id: "azure:o/J/\(n)", number: n, title: "t", repo: repo, project: "J", sourceBranch: "a", targetBranch: "main", author: "x", isDraft: false, createdAt: .now, url: URL(string: "https://x/\(n)"))
            p.votes = votes; p.myVote = myVote; p.checks = checks; return p
        }
        var snap = CISnapshot()
        snap.myPullRequests = [pr(1, repo: "Backend", votes: ReviewVotes(approved: 1)),
                               pr(2, repo: "backend", votes: ReviewVotes(approved: 1), checks: [PolicyCheck(name: "ci", status: .queued, isBlocking: true, isExpired: true)]),
                               pr(3, repo: "outro", votes: ReviewVotes(approved: 1))]
        snap.reviewRequests = [pr(10, repo: "backend", myVote: 0), pr(11, repo: "backend", myVote: 0)]
        let b = CIPresentation.projectBadges(repo: "BACKEND", snap: snap)
        XCTAssertEqual(b.map(\.badge.text), ["PR 2", "revisar 2"], "sem diferenciar maiúsculas")
        XCTAssertEqual(b[0].badge.tone, .bad, "um dos PRs está com a CI expirada: a pior situação manda")
        XCTAssertEqual(b[0].url?.absoluteString, "https://x/2", "clicar abre o PR que está pior")
        XCTAssertEqual(CIPresentation.projectBadges(repo: "outro", snap: snap).map(\.badge.text), ["PR 1"])
        XCTAssertTrue(CIPresentation.projectBadges(repo: "nada", snap: snap).isEmpty)
    }
}

@MainActor
final class CIFreshnessTests: XCTestCase {
    func testTheBoardIsReloadedAtLeastEveryHalfMinuteAndAManualRefreshForcesIt() async {
        var clock = Date(timeIntervalSince1970: 1_000)
        let loader = BoardLoader(now: { clock })
        var calls = 0
        func fetch() async throws -> BoardSnapshot { calls += 1; var b = BoardSnapshot(); b.fetchedAt = clock; return b }
        _ = await loader.load(force: false, settings: BoardSettings(), fetch: fetch)
        clock = clock.addingTimeInterval(10); _ = await loader.load(force: false, settings: BoardSettings(), fetch: fetch); XCTAssertEqual(calls, 1, "10 s: ainda vale o cache")
        clock = clock.addingTimeInterval(5); _ = await loader.load(force: false, settings: BoardSettings(), fetch: fetch); XCTAssertEqual(calls, 2, "passou de 12 s: relê, então cada leitura de 15 s traz o board novo")
        _ = await loader.load(force: true, settings: BoardSettings(), fetch: fetch); XCTAssertEqual(calls, 3, "o botão de atualizar força")
        XCTAssertEqual(CIStore.backgroundInterval, 30); XCTAssertEqual(CIStore.pollInterval, 15)
        XCTAssertLessThan(CIStore.minInterval, CIStore.pollInterval, "a leitura periódica nunca é barrada pelo intervalo mínimo")
    }

    func testRefreshPassesTheForceFlagAndOpeningTheTabForcesAtMostEveryFifteenSeconds() async {
        var flags: [Bool] = []
        var clock = Date(timeIntervalSince1970: 5_000)
        let store = CIStore(fetch: { full in flags.append(full); var s = CISnapshot(); s.fetchedAt = clock; return s }, now: { clock })
        await store.refresh(); await store.refresh(force: true)
        XCTAssertEqual(flags, [false, true], "a leitura de fundo não força o board; a manual força")
        flags = []
        store.setTabVisible(true); try? await Task.sleep(for: .milliseconds(150))
        store.setTabVisible(false); store.setTabVisible(true); try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(flags, [true], "abrir a aba força uma vez; reabrir em seguida não repete")
        clock = clock.addingTimeInterval(20); store.setTabVisible(false); store.setTabVisible(true); try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(flags, [true, true], "passados 15 s, abrir de novo atualiza")
        store.setTabVisible(true); store.setTabVisible(false)          // duas telas à vista (notch e barra lateral); uma fecha
        XCTAssertTrue(store.tabVisible, "enquanto alguma tela mostra o Azure, o ritmo continua rápido")
        store.setTabVisible(false); store.setTabVisible(false)
        XCTAssertFalse(store.tabVisible, "todas fechadas: volta ao ritmo de fundo (e fechar a mais não deixa a conta negativa)")
        store.setTabVisible(true); XCTAssertTrue(store.tabVisible)
    }
}

@MainActor
final class CITickerTests: XCTestCase {
    private func item(_ id: String, tone: CITone = .warn) -> TickerItem { TickerItem(id: id, text: "texto \(id)", tone: tone, symbol: "bell", area: .board, critical: tone == .bad) }

    func testOneSentenceAtATimeInOrderThenTheStripCollapses() {
        let t = CITicker(); t.duration = 3_600
        t.enqueue(item("a")); XCTAssertEqual(t.current?.id, "a")
        t.enqueue(item("b")); t.enqueue(item("c"))
        XCTAssertEqual(t.current?.id, "a"); XCTAssertEqual(t.more, 2, "as outras esperam (+2)")
        t.tick(); XCTAssertEqual(t.current?.id, "b"); XCTAssertEqual(t.more, 1)
        t.tick(); XCTAssertEqual(t.current?.id, "c"); XCTAssertEqual(t.more, 0)
        t.tick(); XCTAssertNil(t.current, "acabou a fila: a faixa recolhe")
    }

    func testAtMostThreeInARowAndTheRestOnlyLiveInTheWingAndTheTab() {
        let t = CITicker(); t.duration = 3_600
        for n in 1...6 { t.enqueue(item("i\(n)")) }
        XCTAssertEqual(t.current?.id, "i1"); XCTAssertEqual(t.more, 5)
        t.tick(); t.tick(); XCTAssertEqual(t.current?.id, "i3")
        t.tick(); XCTAssertNil(t.current, "depois de 3 frases seguidas a faixa recolhe, e as demais não passam")
        XCTAssertEqual(t.more, 0)
    }

    func testTheSameNewsDoesNotRepeatUntilItsCauseGoesAwayAndComesBack() {
        let t = CITicker(); t.duration = 3_600
        t.enqueue(item("x")); t.enqueue(item("x")); XCTAssertEqual(t.more, 0, "duplicada na fila: ignorada")
        t.tick(); XCTAssertNil(t.current)
        t.enqueue(item("x")); XCTAssertNil(t.current, "já passou uma vez")
        t.forget("x"); t.enqueue(item("x")); XCTAssertEqual(t.current?.id, "x", "a causa sumiu e voltou: passa de novo")
    }

    func testDisabledTickerShowsNothingAndDismissClearsEverything() {
        let t = CITicker(); t.duration = 3_600
        t.isEnabled = { false }; t.enqueue(item("a")); XCTAssertNil(t.current)
        t.isEnabled = { true }; t.enqueue(item("a")); t.enqueue(item("b")); t.dismiss()
        XCTAssertNil(t.current); XCTAssertEqual(t.more, 0)
    }

    func testTheClockAdvancesUnlessTheMouseIsOnItOrThePillIsNotVisible() async {
        let t = CITicker(); t.duration = 0.1
        t.enqueue(item("a")); t.enqueue(item("b"))
        t.setHovering(true); try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(t.current?.id, "a", "o mouse em cima segura a frase")
        t.setHovering(false); try? await Task.sleep(for: .milliseconds(300))
        XCTAssertNotEqual(t.current?.id, "a", "solto, o relógio segue")
        let u = CITicker(); u.duration = 0.1; u.enqueue(item("p")); u.enqueue(item("q")); u.setVisible(false)
        try? await Task.sleep(for: .milliseconds(300)); XCTAssertEqual(u.current?.id, "p", "pílula aberta ou com pedido do Claude: a faixa espera")
        u.setVisible(true); try? await Task.sleep(for: .milliseconds(300)); XCTAssertNotEqual(u.current?.id, "p")
    }

    func testTheSentenceIsShortAndMapsKindToToneAndArea() {
        XCTAssertEqual(TickerItem.shorten("curto", to: 44), "curto")
        let long = TickerItem.shorten(String(repeating: "abcdef ", count: 20), to: 44)
        XCTAssertLessThanOrEqual(long.count, 44); XCTAssertTrue(long.contains("…"))
        func alert(_ k: CIAlert.Kind) -> CIAlert { CIAlert(id: "x.\(k.rawValue)", kind: k, title: "Título", detail: "d", url: nil, since: .now) }
        XCTAssertEqual(TickerItem.from(alert(.buildFailed)).tone, .bad); XCTAssertTrue(TickerItem.from(alert(.buildFailed)).critical)
        XCTAssertEqual(TickerItem.from(alert(.itemInReview)).tone, .warn); XCTAssertEqual(TickerItem.from(alert(.itemInReview)).area, .board)
        XCTAssertEqual(TickerItem.from(alert(.newItem)).tone, .info); XCTAssertEqual(TickerItem.from(alert(.ready)).tone, .ok)
        XCTAssertEqual(TickerItem.from(alert(.comments)).area, .prs)
        XCTAssertEqual(CIAlert.Kind.itemInReview.symbol, "arrow.triangle.pull", "sem o olho")
    }

    func testThePillGrowsByTheStripHeightOnlyWhileASentenceIsShown() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("tk-\(UUID().uuidString)")))
        let ticker = CITicker(); ticker.duration = 3_600; shell.ticker = ticker
        let layout = NotchLayout(), notch = NotchMetrics(width: 190, height: 32)
        func height() -> CGFloat {
            layout.size(.extended, notch: notch, sessions: [], extras: NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: shell, sessionsEmpty: true)).height
        }
        let closed = height()
        ticker.enqueue(item("a")); XCTAssertEqual(height(), closed + NotchLayout.tickerHeight)
        ticker.dismiss(); XCTAssertEqual(height(), closed)
        XCTAssertTrue(LayoutSettings().ciTickerEnabled)
    }

    func testThePillStillGrowsForTheStripWhenAnotherTabHasItsOwnScreen() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("tk-\(UUID().uuidString)")))
        let ticker = CITicker(); ticker.duration = 3_600; shell.ticker = ticker; shell.choice = .projects
        let modules = ModuleRegistry.standard(store: SessionStore(provider: FakeProvider()), music: .disabled, defaults: ScratchDefaults.make("tk"), notes: true, projects: true)
        ticker.enqueue(item("a"))
        XCTAssertTrue(NotchTabs.extras(music: .disabled, pending: 0, modules: modules, shell: shell, sessionsEmpty: true).ticker, "a frase da faixa cai sobre o notch se a pílula não cresce")
    }

    func testTheWingCountsHowManyAlertsOfTheSameKindAreWaiting() {
        let src = CIAlertSource(); let t0 = Date()
        src.now = { t0 }
        func prs(_ n: Int, mine: Bool = false) -> [PullRequestSummary] {
            (1...n).map { i in var p = PullRequestSummary(provider: .azure, id: "azure:o/J/\(i)", number: i, title: "t", repo: "r", project: "J", sourceBranch: "a", targetBranch: "main", author: "x", isDraft: false, createdAt: t0, url: nil); p.votes.rejected = 1; return p }
        }
        var snap = CISnapshot(); snap.fetchedAt = t0
        src.ingest(snap)
        snap.myPullRequests = prs(3)
        src.ingest(snap)
        let wings = src.alerts.filter { $0.wing.glyph == CIAlert.Kind.changesRequested.symbol }.map(\.wing.text)
        XCTAssertEqual(wings, ["3", "3", "3"], "três PRs rejeitados: a asa mostra 3")
        snap.myPullRequests = prs(1); src.ingest(snap)
        XCTAssertEqual(src.alerts.first { $0.wing.glyph == CIAlert.Kind.changesRequested.symbol }?.wing.text, "", "só um: sem número")
    }
}

@MainActor
final class ItemMarkerTests: XCTestCase {
    private func alert(_ id: String, _ kind: CIAlert.Kind) -> CIAlert { CIAlert(id: id, kind: kind, title: "t", detail: "d", url: nil, since: .now) }

    func testItemAlertsBecomeMarksOnTheirRowsInsteadOfAListedTwice() {
        let all = [alert("ci.item.6671.new", .newItem), alert("ci.item.4602.review", .itemInReview), alert("ci.pr.x.comments", .comments), alert("ci.build.k", .buildFailed)]
        XCTAssertEqual(CIPresentation.itemMarkers(all), [6671: .new, 4602: .enteredReview])
        XCTAssertEqual(CIPresentation.panelAlerts(all, area: .board).count, 0, "no Board, o aviso do item vira marca na linha: não repete em 'Avisos'")
        XCTAssertEqual(CIPresentation.panelAlerts(all, area: .prs).map(\.kind), [.comments], "nas outras áreas, os avisos continuam")
        XCTAssertEqual(CIPresentation.panelAlerts(all, area: .pipelines).map(\.kind), [.buildFailed])
        let both = [alert("ci.item.9.new", .newItem), alert("ci.item.9.review", .itemInReview)]
        XCTAssertEqual(CIPresentation.itemMarkers(both)[9], .enteredReview, "novo no meu nome e em revisão: vale o que pede mais")
        XCTAssertTrue(CIPresentation.itemMarkers([alert("lixo", .newItem)]).isEmpty, "id fora do formato é ignorado")
    }

    func testTheMarkedBadgeSaysNewAndKeepsWhatTheRowAlreadySaid() {
        let base = CIBadge(text: "você revisa", tone: .warn)
        XCTAssertEqual(CIPresentation.markedBadge(base, marker: nil), base)
        XCTAssertEqual(CIPresentation.markedBadge(CIBadge(text: "seu item", tone: .info), marker: .new), CIBadge(text: "novo", tone: .neutral))
        XCTAssertEqual(CIPresentation.markedBadge(base, marker: .enteredReview), CIBadge(text: "novo · você revisa", tone: .warn))
        XCTAssertEqual(CIPresentation.markedBadge(nil, marker: .enteredReview)?.text, "novo")
    }

    func testOpeningAnItemMarksItsAlertsAsSeenButTheCauseStaysTracked() {
        let src = CIAlertSource(); let t0 = Date(); src.now = { t0 }
        func item(_ n: Int, mine: Bool) -> WorkItemSummary {
            WorkItemSummary(id: "i\(n)", number: n, title: "t", type: "Bug", state: "Aprovado", project: "J", assignedTo: "eu", assignedToMe: mine, stateChangedAt: t0, url: nil)
        }
        var snap = CISnapshot(); snap.fetchedAt = t0
        var b = BoardSnapshot(); b.myItems = [item(1, mine: true)]; snap.board = b
        src.ingest(snap)                                                       // linha de base
        b.myItems.append(item(2, mine: true)); snap.board = b
        src.ingest(snap)
        XCTAssertEqual(src.visibleAlerts.map(\.id), ["ci.item.2.new"])
        src.dismissItem(2)
        XCTAssertTrue(src.visibleAlerts.isEmpty, "abrir o item marca como visto")
        src.ingest(snap)
        XCTAssertTrue(src.visibleAlerts.isEmpty, "e não volta enquanto o item continuar lá")
    }

}

final class AreaAttentionTests: XCTestCase {
    private func alert(_ kind: CIAlert.Kind) -> CIAlert { CIAlert(id: "\(kind)", kind: kind, title: "t", detail: "d", url: nil, since: Date()) }
    func testWorstSeverityAndCountPerArea() {
        let list = [alert(.buildFailed), alert(.approval), alert(.conflict)]
        XCTAssertEqual(CIPresentation.areaAttention(list, area: .pipelines)?.count, 2)
        XCTAssertEqual(CIPresentation.areaAttention(list, area: .pipelines)?.tone, .bad)
        XCTAssertEqual(CIPresentation.areaAttention(list, area: .prs)?.tone, .warn)
        XCTAssertNil(CIPresentation.areaAttention(list, area: .board))
    }
}

@MainActor
final class HoverCICardTests: XCTestCase {
    private func card() -> Alert { Alert(id: "ci", module: .ci, type: .error, state: .error, source: "Azure", title: "t", detail: "d", wing: WingSummary(glyph: "x"), since: Date()) }
    func testHoverDoesNotExpandWhileTheCICardIsShowing() {
        let store = SessionStore(provider: FakeProvider())
        store.externalAlertPill = true
        XCTAssertTrue(store.hoverExpands, "sem cartão, passar o mouse abre a lista")
        store.showCICard(card())
        XCTAssertEqual(store.mode, .mini); XCTAssertFalse(store.hoverExpands, "com o cartão, os botões precisam ser clicáveis")
        store.showCICard(card(), now: Date().addingTimeInterval(-3_600))
        XCTAssertTrue(store.hoverExpands, "o cartão expirou")
    }
}

/// O filtro "Só meus" do Repos: o que é meu (atribuído a mim, ou com um PR esperando o meu voto) fica; o resto das pessoas some e é contado.
final class OnlyMineFilterTests: XCTestCase {
    private func pr(_ n: Int, myVote: Int?) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/J/\(n)", number: n, title: "t", repo: "r", project: "J", sourceBranch: "a", targetBranch: "main", author: "x", isDraft: false, createdAt: Date(timeIntervalSince1970: 0), url: nil)
        p.myVote = myVote; return p
    }
    private func item(_ n: Int, mine: Bool, prs: [PullRequestSummary] = []) -> WorkItemSummary {
        var i = WorkItemSummary(id: "i\(n)", number: n, title: "t", type: "Enabler", state: "Code Review", project: "J", assignedTo: mine ? "eu" : "outro", assignedToMe: mine, stateChangedAt: Date(timeIntervalSince1970: 0), url: nil)
        i.linkedPRs = prs; return i
    }

    private func boardItem(_ n: Int, _ state: String, mine: Bool) -> WorkItemSummary { var i = item(n, mine: mine); i = WorkItemSummary(id: i.id, number: n, title: "t", type: "Bug", state: state, project: "J", assignedTo: mine ? "eu" : "outro", assignedToMe: mine, stateChangedAt: i.stateChangedAt, url: nil); return i }

    func testOnlyMineShowsMyItemsByStageAndCountsTheOthersHidden() {
        var b = BoardSnapshot()
        b.myItems = [boardItem(1, "Code Review", mine: true), boardItem(2, "Em desenvolvimento", mine: true), boardItem(3, "Resolvido", mine: true)]
        b.teamItems = [boardItem(1, "Code Review", mine: true), boardItem(4, "Code Review", mine: false), boardItem(5, "Em desenvolvimento", mine: false)]
        b.flows = ["J|Bug": ["New", "Em desenvolvimento", "Code Review", "Done"].map { WorkflowState(name: $0, category: .inProgress) }]
        var s = BoardSettings(); s.resolvedStates = ["Resolvido"]
        let l = CIPresentation.boardLayout(b, settings: s, onlyMine: true)
        XCTAssertEqual(l.groups.map(\.title), ["Em desenvolvimento", "Code Review"], "pela ordem do fluxo, não por posse: o item 1 não aparece duas vezes")
        XCTAssertEqual(l.groups.flatMap(\.items).map(\.number), [2, 1])
        XCTAssertEqual(l.parked.map(\.number), [3], "o resolvido fica recolhido")
        XCTAssertEqual(l.hiddenOthers, 2)
    }

    func testAllAddsTheTeamItemsOfTheChosenStagesWithoutDuplicates() {
        var b = BoardSnapshot()
        b.myItems = [boardItem(1, "Code Review", mine: true)]
        b.teamItems = [boardItem(1, "Code Review", mine: true), boardItem(4, "Code Review", mine: false), boardItem(5, "Em desenvolvimento", mine: false)]
        var s = BoardSettings(); s.teamStages = ["Code Review"]
        let l = CIPresentation.boardLayout(b, settings: s, onlyMine: false)
        XCTAssertEqual(l.groups.flatMap(\.items).map(\.number), [1, 4], "o 5 está numa etapa não escolhida e o 1 não repete")
        XCTAssertEqual(l.hiddenOthers, 0)
        s.teamStages = ["Em desenvolvimento", "Code Review"]
        XCTAssertEqual(Set(CIPresentation.boardLayout(b, settings: s, onlyMine: false).groups.flatMap(\.items).map(\.number)), [1, 4, 5])
    }

    func testStageChoicesAreTheInProgressStagesPlusTheChosenOnes() {
        var b = BoardSnapshot()
        b.flows = ["J|Bug": [WorkflowState(name: "New", category: .proposed), WorkflowState(name: "Em desenvolvimento", category: .inProgress), WorkflowState(name: "Code Review", category: .inProgress), WorkflowState(name: "Done", category: .completed)]]
        XCTAssertEqual(b.stageChoices(order: ["New", "Em desenvolvimento", "Code Review", "Done"], chosen: ["Code Review", "Etapa Minha"]), ["Em desenvolvimento", "Code Review", "Etapa Minha"])
    }
}

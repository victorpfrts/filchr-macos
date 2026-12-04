import AppKit
import SwiftUI
import XCTest
@testable import Filchr

/// Notch em tela única (ADR 2026-11-16, revisão): Agora, Azure no seu nome e a barra "Abrir".
@MainActor
final class UnifiedNotchTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func p(_ path: String, group: Bool = false, kids: [String] = []) -> Project {
        Project(path: path, isGroup: group, children: kids.map { Project(path: $0) })
    }

    func testGroupsOpenThroughTheirRepos() {
        var group = p("/j", group: true)
        group.children = [Project(path: "/j/acme-backend", branch: "main"), Project(path: "/j/adrs"), Project(path: "/j/acme-app", branch: "dev")]
        let all = LaunchTargets.flatten([p("/d/notas-soltas"), group])
        XCTAssertEqual(all.map(\.name), ["notas-soltas", "j", "acme-backend", "adrs", "acme-app"], "com ou sem git, e o grupo também (dá para fixar a pasta do grupo)")
    }

    func testWithoutHistoryTheLastTouchedRepoComesFirst() {
        let all = [p("/a"), p("/b"), p("/c"), p("/d")]
        let activity = ["/c": t0, "/d": t0.addingTimeInterval(60)]
        XCTAssertEqual(LaunchTargets.recents(all, lastUsed: [:], activity: activity).map(\.name), ["d", "c", "a"])
        XCTAssertEqual(LaunchTargets.recents(all, lastUsed: ["/b": t0], activity: activity).map(\.name), ["b", "d", "c"], "o uso pelo Filchr vem antes da data do git")
    }

    func testRecentsFollowTheLastUseThenTheListOrder() {
        let all = [p("/a"), p("/b"), p("/c"), p("/d")]
        XCTAssertEqual(LaunchTargets.recents(all, lastUsed: [:]).map(\.name), ["a", "b", "c"], "sem histórico: os primeiros")
        let used = ["/c": t0, "/d": t0.addingTimeInterval(60)]
        XCTAssertEqual(LaunchTargets.recents(all, lastUsed: used).map(\.name), ["d", "c", "a"])
    }

    func testSearchPutsPrefixMatchesFirst() {
        let all = [p("/h/app-v2-hoodie-plus"), p("/h/api-v2-hoodie-plus"), p("/x/Hoodie+")]
        XCTAssertEqual(LaunchTargets.matches(all, query: "hoo", lastUsed: [:]).first?.name, "Hoodie+", "quem começa com o texto vem primeiro")
        let used = ["/h/app-v2-hoodie-plus": t0]
        XCTAssertEqual(LaunchTargets.matches(all, query: "hoo", lastUsed: used).map(\.name), ["Hoodie+", "app-v2-hoodie-plus", "api-v2-hoodie-plus"], "entre iguais, o mais usado")
        XCTAssertTrue(LaunchTargets.matches(all, query: "  ", lastUsed: [:]).isEmpty)
    }

    func testPinsKeepYourOrderUpToFour() {
        var stored: [String] = []
        let pins = LauncherPins(get: { stored }, set: { stored = $0 })
        for path in ["/a", "/b", "/c", "/d", "/e"] { pins.toggle(path) }
        XCTAssertEqual(pins.paths, ["/a", "/b", "/c", "/d"], "cheio: o quinto não entra")
        XCTAssertTrue(pins.isFull)
        pins.move("/c", by: -1); XCTAssertEqual(pins.paths, ["/a", "/c", "/b", "/d"])
        pins.move("/a", by: -1); XCTAssertEqual(pins.paths.first, "/a", "não passa da ponta")
        pins.toggle("/b"); XCTAssertEqual(stored, ["/a", "/c", "/d"], "desafixar grava")
        let all = [p("/a"), p("/c"), p("/z")]
        XCTAssertEqual(LaunchTargets.pinned(all, paths: ["/c", "/sumiu", "/a"]).map(\.name), ["c", "a"], "na sua ordem; o que sumiu não aparece")
    }

    func testPinnedComeFirstInTheSearch() {
        let all = [p("/h/hoodie-api"), p("/x/app-hoodie")]
        XCTAssertEqual(LaunchTargets.matches(all, query: "hoo", lastUsed: [:]).first?.name, "hoodie-api")
        XCTAssertEqual(LaunchTargets.matches(all, query: "hoo", lastUsed: [:], pinned: ["/x/app-hoodie"]).first?.name, "app-hoodie", "fixo antes de tudo")
    }

    func testUsageIsRememberedAndCapped() {
        let d = UserDefaults(suiteName: "usage.\(UUID().uuidString)")!
        let u = ProjectUsage(defaults: d)
        for i in 0..<55 { u.record("/p\(i)", at: t0.addingTimeInterval(Double(i))) }
        XCTAssertEqual(u.lastUsed.count, 50, "guarda as 50 mais novas")
        XCTAssertNil(u.lastUsed["/p0"])
        XCTAssertEqual(ProjectUsage(defaults: d).lastUsed["/p54"], t0.addingTimeInterval(54), "sobrevive a uma nova abertura")
    }

    func testOpeningATerminalCountsAsUse() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("un-\(UUID().uuidString)")))
        s.projectUsage = ProjectUsage(defaults: UserDefaults(suiteName: "usage2.\(UUID().uuidString)")!)
        s.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        s.openTerminal(.shell, in: NSTemporaryDirectory(), forceNew: true)
        XCTAssertNotNil(s.projectUsage.lastUsed[NSTemporaryDirectory()])
        s.terminalList.forEach { s.end($0) }
    }

    private func pr(_ n: Int, mine: Bool = true, createdDaysAgo: Double = 0, draft: Bool = false) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/J/\(n)", number: n, title: "PR \(n)", repo: "backend", project: "J", sourceBranch: "a", targetBranch: "main",
                                   author: mine ? "Eu" : "Ana", isDraft: draft, createdAt: t0.addingTimeInterval(-createdDaysAgo * 86_400), url: URL(string: "https://x/\(n)"))
        p.authorIsMe = mine
        if !mine { p.myVote = 0 }
        return p
    }
    private func item(_ n: Int, state: String = "Em desenvolvimento", daysAgo: Double = 0, updatedDaysAgo: Double = 0) -> WorkItemSummary {
        var w = WorkItemSummary(id: "wi\(n)", number: n, title: "T\(n)", type: "Bug", state: state, project: "J", assignedTo: "Eu", assignedToMe: true, stateChangedAt: t0.addingTimeInterval(-daysAgo * 86_400), url: nil)
        w.updatedAt = t0.addingTimeInterval(-updatedDaysAgo * 86_400)
        return w
    }

    func testBoardShowsOnlyItemsInProgressTouchedInTheLastWeek() {
        let flows = ["J|Bug": [WorkflowState(name: "Em desenvolvimento", category: .inProgress), WorkflowState(name: "Code Review", category: .inProgress),
                               WorkflowState(name: "Pronto", category: .resolved)]]
        let items = [item(1), item(2, state: "Pronto"), item(3, state: "Resolvido"), item(4, state: "Code Review", updatedDaysAgo: 8), item(5, state: "Code Review", daysAgo: 20, updatedDaysAgo: 2)]
        let s = UnifiedNotchModel.azure(myPRs: [], items: items, flows: flows, now: t0, settings: BoardSettings())
        XCTAssertEqual(Set(s.board.map(\.number)), ["#1", "#5"], "sai o resolvido (pela categoria do Azure ou, sem ela, pelo nome) e o que não mexe há mais de 7 dias")
    }

    func testPRsAreOnlyYoursWithTheirStatusProblemsFirst() {
        var broken = pr(7); broken.checks = [PolicyCheck(name: "build", status: .rejected, isBlocking: true, isExpired: false)]
        var changes = pr(8); changes.votes = ReviewVotes(waitingForAuthor: 1)
        var approved = pr(9); approved.votes = ReviewVotes(approved: 2)
        let waiting = pr(10)
        var closed = pr(11); closed.isOpen = false
        var old = pr(12, createdDaysAgo: 20); old.lastActivityAt = t0.addingTimeInterval(-8 * 86_400)
        var revived = pr(13, createdDaysAgo: 30); revived.lastActivityAt = t0.addingTimeInterval(-86_400); revived.votes = ReviewVotes(approved: 1)
        let s = UnifiedNotchModel.azure(myPRs: [approved, waiting, changes, broken, closed, old, revived], items: [], now: t0, settings: BoardSettings())
        XCTAssertFalse(s.prs.contains { $0.number == "PR #12" }, "sem atividade nos últimos 7 dias: sai")
        XCTAssertEqual(s.prs.last?.number, "PR #13", "criado há um mês, mas com voto ontem: entra")
        XCTAssertEqual(s.prs.last?.age, "1 d", "o tempo conta da última atividade")
        XCTAssertEqual(s.prs.map(\.why), ["CI falhou", "mudança pedida", "aguardando revisão", "aprovado", "aprovado"], "só os seus abertos; o que quebrou primeiro, o aprovado por último")
        XCTAssertEqual(s.prs.map(\.level), [.broken, .needsYou, .plain, .good, .good])
        XCTAssertEqual(s.prs.first?.number, "PR #7")
    }

    func testAnAlertMarksTheLineOfItsPRAndItsItemAndMovesItToTheTop() {
        var broken = pr(7); broken.checks = [PolicyCheck(name: "build", status: .rejected, isBlocking: true, isExpired: false)]
        var approved = pr(9); approved.votes = ReviewVotes(approved: 1)
        let check = CIAlert(id: "ci.pr.\(approved.id).conflict", kind: .conflict, title: "PR #9 com conflito", detail: "", url: nil, since: t0)
        let newItem = CIAlert(id: "ci.item.8120.new", kind: .newItem, title: "Novo item no seu nome · #8120", detail: "", url: nil, since: t0)
        let review = CIAlert(id: "ci.item.8120.review", kind: .itemInReview, title: "Item #8120 em revisão", detail: "", url: nil, since: t0)
        let pipeline = CIAlert(id: "ci.build.k", kind: .buildFailed, title: "Build falhou", detail: "", url: nil, since: t0)
        let s = UnifiedNotchModel.azure(alerts: [check, newItem, review, pipeline], myPRs: [broken, approved], items: [item(1040), item(8120)], now: t0, settings: BoardSettings())
        XCTAssertEqual(s.prs.map(\.number), ["PR #9", "PR #7"], "o PR com aviso novo sobe, mesmo que o outro esteja pior")
        XCTAssertEqual(s.prs.first?.mark?.tone, .orange, "conflito: laranja"); XCTAssertNil(s.prs.last?.mark, "o PR sem aviso não é marcado")
        XCTAssertEqual(s.board.map(\.number), ["#8120", "#1040"], "o item com aviso sobe")
        XCTAssertEqual(s.board.first?.mark?.tone, .blue); XCTAssertEqual(s.board.first?.mark?.itemNumber, 8120)
        XCTAssertEqual(s.board.first?.mark?.label, "em revisão", "entre novo e em revisão, o que importa mais")
        XCTAssertEqual(Set(s.board.first?.mark?.alertIDs ?? []), [newItem.id, review.id])
        XCTAssertFalse(s.prs.contains { $0.mark?.tone == .red }, "pipeline não marca nenhuma linha")
    }

    func testBoardLinesTakeTheAzureTypeColorAndCarryTheirCard() {
        var w = item(8087, state: "Code Review"); w.summary = "Abre um painel em branco."
        var p = pr(3823); p.votes = ReviewVotes(approved: 1, noVote: 1); p.openComments = 2
        p.checks = [PolicyCheck(name: "build", status: .approved, isBlocking: true, isExpired: false)]
        w.linkedPRs = [p]
        let s = UnifiedNotchModel.azure(myPRs: [], items: [w], typeColors: ["J|Bug": "00FF00"], now: t0, settings: BoardSettings())
        XCTAssertNotNil(s.board.first?.tint, "a cor do tipo que o Azure informa para o projeto")
        XCTAssertEqual(AzureTypeColor.hex(project: "X", type: "User Story", colors: [:]), "009CCC", "sem a do projeto, a padrão do Azure")
        XCTAssertNil(AzureTypeColor.hex(project: "X", type: "Enabler", colors: [:]), "tipo próprio sem cor informada: fica o cinza")
        let card = try? XCTUnwrap(s.board.first?.card)
        XCTAssertEqual(card?.description, "Abre um painel em branco.")
        XCTAssertEqual(card?.prs.first?.status, "CI ok · 1 de 2 aprovações · 2 conversas")
        XCTAssertEqual(card?.prs.first?.warn, false)
    }

    func testDescriptionHTMLBecomesShortPlainText() {
        let html = "<div>Ao abrir a ação&nbsp;órfã:</div><ul><li>painel &quot;undefined&quot;</li><li>Excluir ativo</li></ul><p>Ver <b>tela 70</b></p>"
        XCTAssertEqual(AzureDevOpsParser.plainText(fromHTML: html), "Ao abrir a ação órfã:\n• painel \"undefined\"\n• Excluir ativo\nVer tela 70")
        XCTAssertEqual(AzureDevOpsParser.plainText(fromHTML: String(repeating: "a", count: 700), limit: 10), "aaaaaaaaaa…")
        XCTAssertEqual(AzureDevOpsParser.plainText(fromHTML: ""), "")
    }

    func testBoardPutsStaleItemsFirstAndSummarizesTheStages() {
        let items = [item(1, daysAgo: 0.1), item(2, daysAgo: 30, updatedDaysAgo: 1), item(3, state: "Code Review", daysAgo: 0.2), item(4, daysAgo: 3)]
        let s = UnifiedNotchModel.azure(myPRs: [], items: items, now: t0, settings: BoardSettings())
        XCTAssertEqual(s.board.map(\.number), ["#2", "#4", "#1", "#3"], "parados primeiro (os mais velhos antes); depois o que mudou de etapa por último")
        XCTAssertEqual(s.board.first?.level, .stale)
        XCTAssertEqual(s.stages, "Em desenvolvimento 3 · Code Review 1")
        XCTAssertTrue(s.prs.isEmpty, "sem PR pedindo você, o bloco não aparece")
    }

    func testHeightFollowsWhatIsShown() {
        func model(sessions: Int = 0, azure: Int = 0, azureOn: Bool = true, music: Bool = false, query: String = "", results: Int = 0, recents: Int = 3) -> UnifiedNotchModel {
            let s = (0..<sessions).map { AgentSession(id: "\($0)", project: "p", status: .working, startedAt: t0, updatedAt: t0) }
            let a = AzureSummary(groups: (0..<azure).map { AzureGroup(line: AzureLine(id: "\($0)", kind: .item($0), number: "#\($0)", title: "", state: "", age: "1 d", level: .plain, url: nil), chips: [], detail: nil, stage: "") })
            return UnifiedNotchModel(sessions: s, terminals: [], showAll: false, azureOn: azureOn, azure: a, music: music, query: query,
                                     recents: (0..<recents).map { p("/r\($0)") }, results: (0..<results).map { p("/q\($0)") })
        }
        // Painel = 6 + título 24 + linhas (2 entre elas) + 6; "Abrir" = 4 + campo 30 (+ linhas) + 4; 12 entre os blocos.
        XCTAssertEqual(model().height, 182, "Agora vazio (60), Azure vazio (60), Abrir (38)")
        let row: CGFloat = NotchLayout.rowHeight(AgentSession(id: "x", project: "p", status: .working, startedAt: t0, updatedAt: t0))
        let busy: CGFloat = 220 + 3 * row          // três sessões à vista (as outras rolam, sem "+2"); três blocos de 26, sem rótulo (o resto rola)
        XCTAssertEqual(model(sessions: 5, azure: 6).height, busy)
        XCTAssertEqual(model(azureOn: false, query: "ja", results: 2).height, 174, "digitando: o campo e dois resultados de 30")
        var focused = model(azureOn: false, recents: 2); focused.focused = true
        XCTAssertEqual(focused.height, 194, "com foco e vazio: \"Recentes\" (18) e duas linhas de 30")
        XCTAssertEqual(model(azureOn: false, music: true, recents: 0).height, 138, "o rodapé com a música (16)")
        var pins = model(azureOn: false); pins.pinned = [p("/x")]
        XCTAssertEqual(pins.height, 110, "parado com fixos: os chips cabem na linha do campo")
    }

    // MARK: desenho A de 2026-11-25: o PR vira chip do item

    private func linked(_ w: WorkItemSummary, _ prs: [PullRequestSummary]) -> WorkItemSummary { var w = w; w.linkedPRs = prs; return w }
    private func broken(_ p: PullRequestSummary) -> PullRequestSummary { var p = p; p.checks = [PolicyCheck(name: "Testes", status: .rejected, isBlocking: true, isExpired: false)]; return p }
    private func approved(_ p: PullRequestSummary) -> PullRequestSummary { var p = p; p.votes = ReviewVotes(approved: 1); return p }

    func testAPRBecomesAChipOfItsItemAndStopsBeingALooseLine() {
        let w = linked(item(8131), [approved(pr(418)), approved(pr(3993))])
        let s = UnifiedNotchModel.azure(myPRs: [approved(pr(418)), approved(pr(3993)), approved(pr(3990))], items: [w], now: t0, settings: BoardSettings())
        XCTAssertEqual(s.groups.count, 1)
        XCTAssertEqual(s.groups.first?.chips.map(\.label), ["#418", "#3993"], "na ordem do número")
        XCTAssertEqual(s.groups.first?.chips.map(\.text), ["✓", "✓"])
        XCTAssertNil(s.groups.first?.detail, "tudo aprovado: sem linha de detalhe")
        XCTAssertEqual(s.loose.map(\.number), ["PR #3990"], "o PR que nenhum item à vista cita fica em \"PRs sem card\"")
    }

    func testTheWorstChipPaintsTheGroupAndExplainsItself() {
        let w = linked(item(8107), [approved(pr(3979)), broken(pr(412))])
        let s = UnifiedNotchModel.azure(myPRs: [approved(pr(3979)), broken(pr(412))], items: [w], now: t0, settings: BoardSettings())
        let g = try? XCTUnwrap(s.groups.first)
        XCTAssertEqual(g?.line.level, .broken); XCTAssertEqual(g?.line.why, "CI falhou"); XCTAssertNil(g?.line.tint, "com problema, a cor do bloco é a do problema")
        XCTAssertEqual(g?.detail?.number, "#412"); XCTAssertEqual(g?.detail?.text, "Testes falhou")
        XCTAssertEqual(g?.height, UnifiedMetrics.azureRow + AzureGroup.chipsRow + AzureGroup.detailRow + AzureGroup.bottomPad)
    }

    func testChipStatesFollowTheSeverityOrder() {
        var conflict = pr(1); conflict.hasMergeConflicts = true
        var changes = pr(2); changes.votes = ReviewVotes(waitingForAuthor: 1)
        var talk = pr(3); talk.openComments = 3
        let draft = pr(4, draft: true)
        var waiting = pr(5); waiting.votes = ReviewVotes(noVote: 1)
        let chips = [conflict, changes, talk, waiting, approved(pr(6)), draft].map(AzureChip.make)
        XCTAssertEqual(chips.map(\.text), ["⇄ conflito", "⚠ mudanças", "💬 3", "◔ 1 revisor", "✓", "rascunho"])
        XCTAssertEqual(chips.map(\.rank), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(chips.map(\.isProblem), [true, true, true, false, false, false])
        XCTAssertNil(AzureGroup.worst([chips[5]]), "rascunho não pinta o bloco")
        XCTAssertEqual(AzureChip.make(talk).detail, "3 conversas abertas")
    }

    func testGroupsWithProblemsComeFirstAndAnAlertOnAPRMarksItsItem() {
        let a = linked(item(1), [approved(pr(10))]), b = linked(item(2), [broken(pr(20))]), c = linked(item(3), [approved(pr(30))])
        let alert = CIAlert(id: "ci.pr.\(approved(pr(30)).id).conflict", kind: .conflict, title: "", detail: "", url: nil, since: t0)
        let s = UnifiedNotchModel.azure(alerts: [alert], myPRs: [approved(pr(10)), broken(pr(20)), approved(pr(30))], items: [a, b, c], now: t0, settings: BoardSettings())
        XCTAssertEqual(s.groups.map(\.line.number), ["#3", "#2", "#1"], "aviso novo primeiro (mesmo de um PR do item), depois o problema, depois o resto")
        XCTAssertEqual(s.groups.first?.line.mark?.tone, .orange)
    }

    func testTheHeightCountsTheChipsTheDetailAndTheNotice() {
        let w = linked(item(1), [broken(pr(10))])
        var s = UnifiedNotchModel.azure(myPRs: [broken(pr(10))], items: [w, item(2)], now: t0, settings: BoardSettings())
        XCTAssertEqual(s.rows, [s.groups[0].height, UnifiedMetrics.azureRow], "o bloco com PR é mais alto; o item sem PR é a linha de sempre")
        s.notice = .signedOut
        XCTAssertEqual(s.rows.first, UnifiedMetrics.azureRow, "a faixa de falha ocupa uma linha no topo")
        XCTAssertEqual(AzureSummary(notice: .offline("há 3 min")).rows, [UnifiedMetrics.azureRow, UnifiedMetrics.emptyRow])
    }

    func testAzureFailuresBecomeOneNoticeWithTheLastGoodData() {
        let snap = CISnapshot(fetchedAt: t0.addingTimeInterval(-720))
        XCTAssertNil(AzureNotice.make(.ready(snap), now: t0)); XCTAssertNil(AzureNotice.make(nil, now: t0))
        XCTAssertNil(AzureNotice.make(.loading(previous: snap), now: t0), "lendo de novo não é falha")
        XCTAssertEqual(AzureNotice.make(.failed(.network("x"), previous: snap), now: t0), .offline("há 12 min"))
        XCTAssertEqual(AzureNotice.make(.failed(.http(401), previous: snap), now: t0), .signedOut, "token recusado é sessão expirada")
        XCTAssertEqual(AzureNotice.make(.failed(.signedOut("x"), previous: nil), now: t0), .signedOut)
        XCTAssertEqual(AzureNotice.make(.failed(.http(503), previous: snap), now: t0), .failing(503, "há 12 min"))
        XCTAssertEqual(AzureNotice.make(.failed(.network("x"), previous: nil), now: t0), .offline(""), "nunca leu: sem hora")
        XCTAssertEqual(AzureNotice.signedOut.action, "Copiar comando"); XCTAssertNil(AzureNotice.offline("").action)
    }

    // MARK: desenho B de 2026-11-25: a linha que a asa mostrava acende e sobe

    private func ciAlert(_ pr: PullRequestSummary, _ kind: CIAlert.Kind, _ suffix: String) -> CIAlert {
        CIAlert(id: "ci.pr.\(pr.id).\(suffix)", kind: kind, title: "", detail: "", url: nil, since: t0)
    }

    func testTheItemTheWingShowedGoesFirstAndLights() {
        let a = linked(item(1), [broken(pr(10))]), b = linked(item(2), [broken(pr(20))])
        let prs = [broken(pr(10)), broken(pr(20))]
        let alerts = [ciAlert(prs[0], .checkFailed, "check"), ciAlert(prs[1], .checkFailed, "check")]
        let plain = UnifiedNotchModel.azure(alerts: alerts, myPRs: prs, items: [a, b], now: t0, settings: BoardSettings())
        XCTAssertFalse(plain.groups.contains(where: \.focused), "sem asa na abertura, nada acende")
        let s = UnifiedNotchModel.azure(alerts: alerts, myPRs: prs, items: [a, b], now: t0, settings: BoardSettings(), focus: [alerts[1].id])
        XCTAssertEqual(s.groups.map(\.line.number), ["#2", "#1"], "o da asa sobe, mesmo com os dois no mesmo estado")
        XCTAssertEqual(s.groups.map(\.focused), [true, false])
    }

    func testAllAlertsOfTheWingKindLightAndALoosePRToo() {
        let a = linked(item(1), [broken(pr(10))])
        let prs = [broken(pr(10)), broken(pr(20)), approved(pr(30))]
        let alerts = [ciAlert(prs[0], .checkFailed, "check"), ciAlert(prs[1], .checkFailed, "check")]
        let s = UnifiedNotchModel.azure(alerts: alerts, myPRs: prs, items: [a], now: t0, settings: BoardSettings(), focus: Set(alerts.map(\.id)))
        XCTAssertEqual(s.groups.first?.focused, true)
        XCTAssertEqual(s.loose.map(\.focused), [true, false], "o PR sem card que a asa contava acende e vem antes do aprovado")
        XCTAssertEqual(s.loose.map(\.number), ["PR #20", "PR #30"])
    }

    func testTheWingAlertIsTheOneOfTheRotationAtThatMoment() {
        func alert(_ id: String, glyph: String) -> Filchr.Alert {
            Alert(id: id, module: .ci, type: .error, state: .error, source: "Azure", title: id, caption: id, detail: "", wing: WingSummary(glyph: glyph, text: ""), since: t0, expiresAt: t0.addingTimeInterval(3600))
        }
        let one = alert("a", glyph: "xmark"), two = alert("b", glyph: "arrow.triangle.merge")
        let sel = AlertSelection(primary: one, others: [two])
        let t = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertEqual(AlertWing.current(sel, at: t)?.id, "a")
        XCTAssertEqual(AlertWing.current(sel, at: t.addingTimeInterval(AlertWing.rotationSeconds))?.id, "b", "3 s depois a asa já mostra o segundo")
        XCTAssertEqual(AlertWing.current(AlertSelection(primary: one, others: []), at: t.addingTimeInterval(7))?.id, "a", "com um só, não reveza")
        XCTAssertNil(AlertWing.current(AlertSelection(primary: nil, others: []), at: t))
    }

    func testSearchingTheGroupNameFindsTheFoldersInsideIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("grp-\(UUID().uuidString)/Acme")
        for name in ["acme-backend", "acme-app"] {          // repositórios de verdade para o Filchr: .git com HEAD (sem ele não há branch)
            let git = root.appendingPathComponent(name).appendingPathComponent(".git")
            try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
            try "ref: refs/heads/main\n".write(to: git.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("adrs"), withIntermediateDirectories: true)          // pasta sem git: entra também
        var list = [root.path], groups = [root.path]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 }, groups: { groups }, setGroups: { groups = $0 })
        let s = ShellState(notes: NoteStore(dir: root.deletingLastPathComponent().appendingPathComponent("notes")))
        s.projects = catalog
        s.projectUsage = ProjectUsage(defaults: UserDefaults(suiteName: "grp.\(UUID().uuidString)")!)
        s.launcherQuery = "Acme"
        XCTAssertEqual(UnifiedNotchModel.make(sessions: [], shell: s, showAll: false, music: false, azureOn: false).results.map(\.name), ["Acme"],
                       "antes da leitura só o próprio grupo aparece; as pastas de dentro chegam com ela")
        catalog.refresh()
        for _ in 0..<100 where catalog.projects.first?.children.isEmpty ?? true { try await Task.sleep(for: .milliseconds(20)) }          // o grupo já existe antes; as pastas de dentro chegam com a leitura
        let names = UnifiedNotchModel.make(sessions: [], shell: s, showAll: false, music: false, azureOn: false).results.map(\.name)
        XCTAssertEqual(names.first, "Acme", "o nome igual ao digitado vem primeiro: o próprio grupo")
        XCTAssertEqual(Set(names), ["Acme", "acme-backend", "acme-app", "adrs"], "e as pastas de dentro, com ou sem git")
    }

    func testTheNewNotchIsTheSingleScreen() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("un3-\(UUID().uuidString)")))
        s.newNotch = { true }
        let e = NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true)
        XCTAssertTrue(e.unified); XCTAssertFalse(e.tabs, "sem abas")
        let h = NotchLayout().size(.expanded, notch: NotchMetrics(width: 190, height: 32), sessions: [], extras: e).height
        XCTAssertEqual(h, 32 + NotchLayout.listGap + e.panelHeight! + (NotchLayout.edge - 2))
        s.newNotch = { false }
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true).unified, "desligado: o notch de antes")
    }
}

@MainActor
final class UnifiedNotchSnapshotTests: XCTestCase {
    func testRenderSingleScreen() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("uns-\(UUID().uuidString)")
        for name in ["acme-backend", "api-v2-hoodie-plus", "Filchr"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        var list = ["acme-backend", "api-v2-hoodie-plus", "Filchr"].map { root.appendingPathComponent($0).path }
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 })
        catalog.refresh()
        for _ in 0..<100 where catalog.projects.isEmpty { try await Task.sleep(for: .milliseconds(20)) }

        let shell = ShellState(notes: NoteStore(dir: root.appendingPathComponent("notes")))
        shell.newNotch = { true }; shell.projects = catalog
        shell.projectUsage = ProjectUsage(defaults: UserDefaults(suiteName: "uns.\(UUID().uuidString)")!)
        shell.ciAlerts = ReposNotchTests().source()
        var stored: [String] = []
        shell.launcherPins = LauncherPins(get: { stored }, set: { stored = $0 })
        shell.launcherPins.toggle(root.appendingPathComponent("Filchr").path); shell.launcherPins.toggle(root.appendingPathComponent("acme-backend").path)
        func item(_ n: Int, _ title: String, _ state: String, days: Double) -> WorkItemSummary {
            WorkItemSummary(id: "wi\(n)", number: n, title: title, type: "Bug", state: state, project: "J", assignedTo: "Eu", assignedToMe: true,
                            stateChangedAt: Date().addingTimeInterval(-days * 86_400), url: URL(string: "https://x/\(n)"))
        }
        var board = BoardSnapshot(); board.myItems = [item(1040, "Landing page de apresentação", "Aprovado", days: 32), item(7770, "Visualização de documentos no painel", "Em desenvolvimento", days: 28)]
        var full = CISnapshot(); full.board = board
        let ci = CIStore(fetch: { _ in full }); await ci.refresh(force: true); shell.ci = ci
        let music = MusicStore(provider: StubMusic(playing: true), defaults: ScratchDefaults.make("uns-music"), loadImage: { _ in StubMusic.cover() })
        music.usesStripOnly = { true }; music.refresh()
        for _ in 0..<50 where music.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }

        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "w", project: "acme-backend", cwd: "/tmp", status: .waitingApproval, toolName: "Bash", command: "git push --force", startedAt: .now, updatedAt: .now)))
        var run = AgentSession(id: "r", project: "Filchr", cwd: "/tmp", status: .working, toolName: "Bash", command: "swift test", startedAt: .now.addingTimeInterval(-721), updatedAt: .now); run.phase = .tool
        store.apply(.upsert(run))
        store.isExpanded = true
        let notch = NotchMetrics(width: 190, height: 32)
        let registry = ModuleRegistry(defaults: ScratchDefaults.make("uns-reg"))
        registry.register(ModuleInfo(id: .agents, title: "Agentes", symbol: "agents"), source: AgentsAlertSource(store: store))
        registry.register(ModuleInfo(id: .ci, title: "Repos", symbol: "ci"), source: shell.ciAlerts)

        func render(_ name: String) throws {
            let extras = NotchTabs.extras(music: music, pending: store.pending.count, modules: registry, shell: shell, sessionsEmpty: false, sessions: store.ordered)
            let size = NotchLayout().size(.expanded, notch: notch, sessions: store.ordered, extras: extras)
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music, shell: shell)
            }.environment(\.modules, registry).frame(width: 560, height: size.height + 10).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: 560, height: size.height + 10)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        try render("unified-notch")
        shell.launcherQuery = "hoo"
        try render("unified-notch-typing")
    }
}

@MainActor
final class TerminalTabsSnapshotTests: XCTestCase {
    func testRenderTerminalWithTabs() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tabs-\(UUID().uuidString)")
        for name in ["Acme", "Hoodie+"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        let shell = ShellState(notes: NoteStore(dir: root.appendingPathComponent("notes")))
        shell.newNotch = { true }
        shell.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "printf 'feat/1040 pronto\\n'; cat") }
        shell.openTerminal(.shell, in: root.appendingPathComponent("Hoodie+").path, forceNew: true)
        shell.openTerminal(.claude, in: root.appendingPathComponent("Acme").path, forceNew: true)
        let store = SessionStore(provider: FakeProvider())
        store.hasTabModules = true          // como no app: a pílula abre mesmo sem sessões
        store.isExpanded = true
        let notch = NotchMetrics(width: 190, height: 32)
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: shell, sessionsEmpty: true)
        let size = NotchLayout().size(.expanded, notch: notch, sessions: [], extras: extras)
        let view = ZStack(alignment: .top) { Color(red: 0.2, green: 0.18, blue: 0.27); NotchView(store: store, notch: notch, shell: shell) }
            .frame(width: size.width + 40, height: size.height + 10).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: size.width + 40, height: size.height + 10)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.8)); host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/terminal-tabs.png"))
        shell.terminalList.forEach { shell.end($0) }
    }

    // Conversas recentes no painel Agora: recolhidas por padrão (uma linha), abertas só no clique.
    private func convo(_ n: Int) -> ConversationSummary {
        ConversationSummary(id: "c\(n)", path: "/x/c\(n).jsonl", cwd: "/p/a", title: "Conversa \(n)", updatedAt: Date(timeIntervalSince1970: 2_000_000), bytes: 1)
    }
    private func emptyModel(history: [ConversationSummary], open: Bool) -> UnifiedNotchModel {
        UnifiedNotchModel(sessions: [], terminals: [], showAll: false, azureOn: false, azure: AzureSummary(), music: false, query: "", recents: [], results: [],
                          history: history, historyOpen: open)
    }

    func testRecentsAreOneLineWhenCollapsedAndHiddenWithoutHistory() {
        let none = emptyModel(history: [], open: false)
        let closed = emptyModel(history: (1...24).map(convo), open: false)
        XCTAssertTrue(none.recentsRows.isEmpty, "sem conversas antigas, nada aparece")
        XCTAssertEqual(closed.recentsRows, [UnifiedMetrics.recentsToggle])
        XCTAssertEqual(closed.height - none.height, UnifiedMetrics.recentsToggle + UnifiedMetrics.rowGap)
    }

    func testOpenRecentsShowFourRowsAndTheRestScrolls() {
        let open = emptyModel(history: (1...24).map(convo), open: true)
        let fewer = emptyModel(history: (1...2).map(convo), open: true)
        XCTAssertEqual(open.recentsRows.last, 4 * NotchLayout.historyRow + 3 * NotchLayout.historyGap)
        XCTAssertEqual(fewer.recentsRows.last, 2 * NotchLayout.historyRow + NotchLayout.historyGap, "com poucas, a lista não deixa vão")
    }
}

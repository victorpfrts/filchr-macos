import AppKit
import SwiftUI
import XCTest
@testable import Filchr

/// Repos no notch novo e no app (ADR 2026-11-16, fatia 2): o notch só avisa; o detalhe fica no app.
@MainActor
final class ReposNotchTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func run(_ n: Int, _ state: PipelineState, at: Double = 0) -> PipelineRunSummary {
        PipelineRunSummary(provider: .azure, id: "r\(n)", number: "2026.\(n)", definition: "ci", repo: "backend", project: "Acme", branch: "feature/398", pullRequestNumber: nil, state: state,
                           queuedAt: t0.addingTimeInterval(at), finishedAt: t0.addingTimeInterval(at + 60), requestedBy: "eu", requestedById: "me", url: URL(string: "https://x/\(n)"))
    }
    private func pr(conflicts: Bool = false, comments: Int = 0) -> PullRequestSummary {
        var p = PullRequestSummary(provider: .azure, id: "azure:o/Acme/7", number: 7, title: "Prazos", repo: "backend", project: "Acme", sourceBranch: "a", targetBranch: "main",
                                   author: "eu", isDraft: false, createdAt: t0, url: URL(string: "https://x/pr/7"))
        p.hasMergeConflicts = conflicts; p.openComments = comments
        return p
    }
    private func snap(prs: [PullRequestSummary] = [], runs: [PipelineRunSummary] = []) -> CISnapshot {
        var s = CISnapshot(); s.myPullRequests = prs; s.myRuns = runs; s.fetchedAt = t0; return s
    }
    /// Uma fonte com três avisos: build quebrado, conflito e comentário novo.
    func source() -> CIAlertSource {
        let src = CIAlertSource(defaults: UserDefaults(suiteName: "repos.\(UUID().uuidString)")!)
        src.settings = { CIAlertSettings() }; src.now = { self.t0 }
        src.ingest(snap(prs: [pr()], runs: [run(1, .succeeded)]))
        src.ingest(snap(prs: [pr(conflicts: true, comments: 2)], runs: [run(2, .failed, at: 100), run(1, .succeeded)]))
        return src
    }

    func testWhereEachKindShowsUpInTheNotch() {
        XCTAssertEqual(CIAlert.Kind.buildFailed.notchSurface, .appOnly, "pipeline fica só no app")
        XCTAssertEqual(CIAlert.Kind.checkFailed.notchSurface, .card)
        XCTAssertEqual(CIAlert.Kind.conflict.notchSurface, .card)
        XCTAssertEqual(CIAlert.Kind.changesRequested.notchSurface, .card)
        XCTAssertEqual(CIAlert.Kind.approval.notchSurface, .appOnly)
        XCTAssertEqual(CIAlert.Kind.newItem.notchSurface, .ticker, "notícia: a faixa")
        XCTAssertEqual(CIAlert.Kind.itemInReview.notchSurface, .ticker)
        XCTAssertEqual(CIAlert.Kind.ready.notchSurface, .appOnly, "PR pronto não interrompe")
        XCTAssertEqual(CIAlert.Kind.comments.notchSurface, .appOnly, "comentário novo não interrompe")
        XCTAssertFalse(CIAlert.Kind.comments.notifiesInNotch)
    }

    func testCommentsNoLongerMakeASound() {
        XCTAssertNil(CIAlert(id: "c", kind: .comments, title: "", detail: "", url: nil, since: t0).soundKind)
        XCTAssertNil(CIAlert(id: "b", kind: .buildFailed, title: "", detail: "", url: nil, since: t0).soundKind, "pipeline não toca")
        XCTAssertEqual(CIAlert(id: "k", kind: .checkFailed, title: "", detail: "", url: nil, since: t0).soundKind, .error)
    }

    func testTheNotchListLeavesOutWhatStaysInTheApp() {
        let src = source()
        XCTAssertEqual(Set(src.visibleAlerts.map(\.kind)), [.buildFailed, .conflict, .comments])
        XCTAssertEqual(Set(src.notchAlerts.map(\.kind)), [.conflict], "o comentário e o pipeline ficam só no app")
    }

    func testNewsPassesByAndNeverParksInTheClosedPillWing() {
        let src = CIAlertSource(defaults: UserDefaults(suiteName: "wing.\(UUID().uuidString)")!)
        src.settings = { CIAlertSettings() }; src.now = { self.t0 }
        var a = CISnapshot(); a.board = BoardSnapshot(); a.fetchedAt = t0
        src.ingest(a)
        var b = a; var w = WorkItemSummary(id: "wi1", number: 8120, title: "Novo", type: "Bug", state: "Em desenvolvimento", project: "J", assignedTo: "Eu", assignedToMe: true, stateChangedAt: t0, url: nil)
        w.linkedPRs = []; b.board?.myItems = [w]
        src.ingest(b)
        XCTAssertTrue(src.notchAlerts.contains { $0.kind == .newItem }, "o item novo passa pela faixa")
        XCTAssertFalse(src.alerts.contains { $0.ref == "ci.item.8120.new" }, "e não fica parado na asa da pílula fechada")
    }

    func testTheClosedPillCardOffersTheAppAndAzure() {
        let actions = source().alerts.first?.actions.map(\.id)
        XCTAssertEqual(actions, ["dismiss", "open", "app"], "\"Ver no app\" por último: é o botão em destaque")
    }

    func testAnAlertOpensTheReposWindowInItsAreaWithTheAlertInFocus() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("rp-\(UUID().uuidString)")))
        let src = source(); shell.ciAlerts = src
        let ci = CIStore(fetch: { _ in CISnapshot() }); ci.area = .board; shell.ci = ci
        var opened = 0; shell.openReposWindow = { opened += 1 }
        let build = src.visibleAlerts.first { $0.kind == .buildFailed }!          // pipeline não está mais no notch, mas o Repos ainda o mostra
        shell.openRepos(alertID: build.id)
        XCTAssertEqual(opened, 1, "abre a janela de Repos"); XCTAssertFalse(shell.isFullscreen, "e não a janela de arquivos")
        XCTAssertEqual(shell.reposFocus, build.id)
        XCTAssertEqual(ci.area, .pipelines, "o build abre em Pipelines")
        shell.openRepos(area: .prs)
        XCTAssertNil(shell.reposFocus, "pelo link da aba, sem destaque")
        XCTAssertEqual(ci.area, .prs); XCTAssertEqual(opened, 2)
    }

    func testTheReposWindowOpensOnlyWithAzureAndLetsGoOfItsContentWhenClosed() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("rw-\(UUID().uuidString)")))
        let controller = ReposWindowController(shell: shell)
        controller.activateApp = {}; controller.frameAutosaveName = nil
        controller.show()
        XCTAssertFalse(controller.isOpen, "sem Azure configurado não há o que mostrar")
        shell.ciAlerts = source(); shell.ci = CIStore(fetch: { _ in CISnapshot() })
        shell.reposFocus = "algum"
        controller.show()
        XCTAssertNotNil(controller.window?.contentView, "com Azure, a janela tem conteúdo")
        XCTAssertEqual(controller.window?.title, "Repos")
        controller.close()
        XCTAssertNil(controller.window?.contentView, "fechada, larga o conteúdo")
        XCTAssertNil(shell.reposFocus, "e o destaque some")
        XCTAssertFalse(AppWindowController.ownsMouse(host: ReposWindowController.host))
    }

    func testEachWindowOwnsTheMouseOnItsOwn() {
        AppWindowController.setOwnsMouse(true, host: 1); AppWindowController.setOwnsMouse(true, host: 2)
        AppWindowController.setOwnsMouse(false, host: 1)
        XCTAssertTrue(AppWindowController.ownsMouse, "a de Repos ainda tem o mouse")
        AppWindowController.setOwnsMouse(false, host: 2)
        XCTAssertFalse(AppWindowController.ownsMouse)
    }

    func testTheReposTabFitsItsAlerts() {
        XCTAssertEqual(PanelHeights.repos(alerts: 0, items: 0), 64 + 28, "vazio: o recado")
        XCTAssertEqual(PanelHeights.repos(alerts: 0, items: 2), 148, "só os itens: título 14, duas linhas de 44, Spacer e atalho 22, com 4 espaços de 6")
        XCTAssertEqual(PanelHeights.repos(alerts: 3, items: 5), 376, "dois avisos e três itens à vista, cada seção com o seu \"+N\": 310 de conteúdo e 11 espaços de 6")
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("rp2-\(UUID().uuidString)")))
        shell.newNotch = { true }; shell.ciAlerts = source(); shell.choice = .ci
        let ciItem = TabItem(target: .ci, title: "PRs e CI", tab: nil)
        XCTAssertEqual(NotchTabs.newNotchItems(fromRegistry: [ciItem], music: .disabled).last?.target, .ci)
    }
}

@MainActor
final class ReposSnapshotTestsV3: XCTestCase {
    func testRenderReposTabAndApp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let src = ReposNotchTests().source()
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("rps-\(UUID().uuidString)")))
        shell.ciAlerts = src
        func save(_ view: some View, _ size: CGSize, _ name: String) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
            host.frame = NSRect(origin: .zero, size: size)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3)); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        func item(_ n: Int, _ title: String, _ state: String, days: Double, prs: Int = 0) -> WorkItemSummary {
            var w = WorkItemSummary(id: "azure:o/J/wi/\(n)", number: n, title: title, type: "Bug", state: state, project: "J", assignedTo: "Eu", assignedToMe: true,
                                    stateChangedAt: Date().addingTimeInterval(-days * 86_400), url: URL(string: "https://x/wi/\(n)"))
            w.linkedPRCount = prs; return w
        }
        var board = BoardSnapshot()
        board.myItems = [item(7889, "Vínculo de prazos de ofício e publicação", "Em desenvolvimento", days: 32, prs: 1),
                         item(7961, "Erro de ordenação sequelize", "Code Review", days: 5, prs: 2),
                         item(8004, "Otimização do processamento", "Em desenvolvimento", days: 4),
                         item(8076, "Pesquisa pronta exportação", "Em análise", days: 1)]
        var full = CISnapshot(); full.board = board
        let ci = CIStore(fetch: { _ in full })
        await ci.refresh(force: true)
        let h = PanelHeights.repos(alerts: src.notchAlerts.count, items: board.myItems.count)
        try save(ReposAlertsPanel(shell: shell, ci: ci, alerts: src).padding(12).background(Color.black), CGSize(width: 440, height: h + 24), "new-notch-repos")
        // o cartão da pílula fechada com as três saídas
        let store = SessionStore(provider: FakeProvider())
        let card = src.alerts.first { $0.ref == src.notchAlerts.first { $0.kind == .buildFailed }?.id }!
        store.apply(.upsert(AgentSession(id: "1", project: "Filchr", cwd: "/tmp", status: .working, startedAt: .now, updatedAt: .now)))
        store.showCICard(card)
        let notch = NotchMetrics(width: 190, height: 32)
        let size = NotchLayout().size(store.mode, notch: notch, sessions: [])
        try save(ZStack(alignment: .top) { Color(red: 0.2, green: 0.18, blue: 0.27); NotchView(store: store, notch: notch, shell: shell) }, CGSize(width: 560, height: size.height + 10), "ci-card-three-actions")
    }
}

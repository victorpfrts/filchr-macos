import XCTest
import SwiftUI
@testable import Filchr

/// A tela Repos no app (desenho B de 2026-11-19): o Board em colunas e os PRs em painéis.
@MainActor
final class ReposScreenTests: XCTestCase {
    private func item(_ n: Int, _ title: String, _ state: String, type: String = "Bug", days: Double, prs: Int = 0) -> WorkItemSummary {
        var w = WorkItemSummary(id: "azure:o/J/wi/\(n)", number: n, title: title, type: type, state: state, project: "J", assignedTo: "Eu", assignedToMe: true,
                                stateChangedAt: Date().addingTimeInterval(-days * 86_400), url: URL(string: "https://x/wi/\(n)"))
        w.linkedPRCount = prs; return w
    }
    private func pr(_ n: Int, _ title: String, mine: Bool = true) -> PullRequestSummary {
        PullRequestSummary(provider: .azure, id: "azure:o/J/\(n)", number: n, authorIsMe: mine, isOpen: true, title: title, repo: "minerario", project: "J",
                           sourceBranch: "feat/\(n)", targetBranch: "master", author: mine ? "Eu" : "Gustavo Baptista", isDraft: false, createdAt: Date().addingTimeInterval(-3_600),
                           url: URL(string: "https://x/pr/\(n)"))
    }

    func testTabCountsAndColumnsFollowTheBoard() async throws {
        var board = BoardSnapshot()
        board.myItems = [item(1, "Landing page", "Em desenvolvimento", type: "User Story", days: 1), item(2, "Erro de ordenação", "Code Review", days: 5, prs: 1)]
        var snap = CISnapshot(); snap.board = board; snap.fetchedAt = Date()
        let layout = CIPresentation.boardLayout(board, settings: BoardSettings(), onlyMine: true)
        XCTAssertEqual(layout.groups.reduce(0) { $0 + $1.items.count }, 2)
        XCTAssertEqual(AzureTypeColor.hex(project: "J", type: "Bug", colors: [:]), "CC293D", "o filete do cartão usa a cor do tipo")
    }

    func testColumnsShowEveryInProgressStageEvenWhenEmpty() {
        var board = BoardSnapshot()
        board.flows = ["J|Bug": [WorkflowState(name: "Novo", category: .proposed), WorkflowState(name: "Em desenvolvimento", category: .inProgress),
                                  WorkflowState(name: "Code Review", category: .inProgress), WorkflowState(name: "Homologação", category: .inProgress),
                                  WorkflowState(name: "Resolvido", category: .resolved)]]
        board.myItems = [item(1, "A", "Code Review", days: 1)]
        let settings = BoardSettings()
        let layout = CIPresentation.boardLayout(board, settings: settings, onlyMine: true)
        let cols = ReposScreen.columns(board: board, layout: layout, settings: settings)
        XCTAssertEqual(cols.map(\.0), ["Em desenvolvimento", "Code Review", "Homologação"], "etapas em andamento, vazias também; novo e resolvido ficam de fora")
        XCTAssertEqual(cols.map { $0.1.count }, [0, 1, 0])
        // sem o fluxo lido, só a etapa com item
        var bare = BoardSnapshot(); bare.myItems = board.myItems
        XCTAssertEqual(ReposScreen.columns(board: bare, layout: CIPresentation.boardLayout(bare, settings: settings, onlyMine: true), settings: settings).map(\.0), ["Code Review"])
    }

    func testRenderReposScreen() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        var board = BoardSnapshot()
        board.myItems = [item(1040, "Landing page de apresentação", "Em desenvolvimento", type: "User Story", days: 1),
                         item(7975, "Tailwind 03/11: layout, navegação, auth e home", "Em desenvolvimento", type: "Enabler", days: 4),
                         item(8087, "Ações ambientais órfãs abrem um painel \"undefined\", em branco", "Code Review", days: 0.4, prs: 1),
                         item(8110, "Datas do processo ANM aparecem um dia antes", "Code Review", days: 0.4, prs: 1),
                         item(8092, "Exportar Ações ambientais ignora o filtro", "Code Review", days: 4, prs: 1),
                         item(1042, "Aviso do Ambiental Pro no login", "Aprovado", type: "User Story", days: 0.6)]
        board.flows = ["J|Bug": [WorkflowState(name: "Em desenvolvimento", category: .inProgress), WorkflowState(name: "Code Review", category: .inProgress),
                                  WorkflowState(name: "Homologação", category: .inProgress), WorkflowState(name: "Aprovado", category: .inProgress)]]
        var snap = CISnapshot(); snap.board = board; snap.fetchedAt = Date()
        snap.myPullRequests = [pr(3606, "fix(camadas-info): não quebrar quando a camada…"), pr(3947, "Landing page de apresentação")]
        snap.reviewRequests = [pr(3823, "Exportação de ações ambientais", mine: false)]
        let ci = CIStore(fetch: { _ in snap })
        await ci.refresh(force: true)
        let alerts = CIAlertSource()
        func save(_ area: CIArea, _ name: String) throws {
            ci.area = area
            let view = ReposScreen(store: ci, alerts: alerts).padding(12).frame(width: 900, height: 420).background(Color(white: 0.1)).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: 900, height: 420)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        try save(.board, "repos-board"); try save(.prs, "repos-prs")
    }
}

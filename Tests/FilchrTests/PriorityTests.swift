import XCTest
@testable import Filchr

/// A tabela única de prioridade e a aba ao abrir (ADR 2026-11-16, fatia 3).
@MainActor
final class PriorityTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func alert(_ id: String, _ type: AlertType, state: UIState? = .needsYou, urgent: Bool = false, at: Double = 0) -> Alert {
        Alert(id: id, module: .agents, type: type, state: state, title: id, wing: WingSummary(glyph: "x", text: ""), since: t0.addingTimeInterval(at), urgent: urgent)
    }
    private func winner(_ alerts: [Alert]) -> String? { AlertArbiter.select(alerts, now: t0).primary?.id }

    func testTheOrderIsRequestMeetingDoneErrorMusicUsage() {
        XCTAssertEqual(AlertPriority.standardOrder, [.approval, .meeting, .done, .error, .music, .usage])
        XCTAssertEqual(winner([alert("ci", .error), alert("done", .done, state: .done)]), "done", "concluída não vista ganha de CI quebrado")
        XCTAssertEqual(winner([alert("done", .done, state: .done), alert("meet", .meeting)]), "meet", "compromisso perto ganha de concluída")
        XCTAssertEqual(winner([alert("meet", .meeting), alert("req", .approval)]), "req", "pedido sempre primeiro")
        XCTAssertEqual(winner([alert("music", .music, state: nil), alert("ci", .error)]), "ci")
        XCTAssertEqual(winner([alert("use", .usage, state: nil), alert("music", .music, state: nil)]), "music", "limite normal é o último")
    }

    func testUrgentUsageGoesRightAfterTheRequest() {
        let usage = alert("use", .usage, state: nil, urgent: true)
        XCTAssertEqual(winner([usage, alert("meet", .meeting), alert("done", .done, state: .done)]), "use", "≥ 85%: sobe para o 2º lugar")
        XCTAssertEqual(winner([usage, alert("req", .approval)]), "req", "mas nunca passa o pedido")
    }

    func testTheUsageAlertIsUrgentFromTheThreshold() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.usage(UsageInfo(fiveHour: 0.9, fiveHourResetsAt: .now.addingTimeInterval(600), receivedAt: .now)))
        XCTAssertEqual(AgentsAlertSource(store: store).alerts.first { $0.type == .usage }?.urgent, true)
        store.apply(.usage(UsageInfo(fiveHour: 0.3, fiveHourResetsAt: .now.addingTimeInterval(600), receivedAt: .now)))
        XCTAssertEqual(AgentsAlertSource(store: store).alerts.first { $0.type == .usage }?.urgent, false)
    }

    func testOpeningTabRules() {
        XCTAssertEqual(OpeningTab.decide(terminalOnScreen: true, pending: 2, ciProblems: ["b"], alreadyPulled: [], hasRepos: true), .none, "terminal à vista: fica nele")
        XCTAssertEqual(OpeningTab.decide(terminalOnScreen: false, pending: 1, ciProblems: ["b"], alreadyPulled: [], hasRepos: true), .agents, "pedido vence a quebra")
        XCTAssertEqual(OpeningTab.decide(terminalOnScreen: false, pending: 0, ciProblems: ["b"], alreadyPulled: [], hasRepos: true), .repos(["b"]))
        XCTAssertEqual(OpeningTab.decide(terminalOnScreen: false, pending: 0, ciProblems: ["b"], alreadyPulled: ["b"], hasRepos: true), .none, "já puxou: a última aba vale")
        XCTAssertEqual(OpeningTab.decide(terminalOnScreen: false, pending: 0, ciProblems: ["b"], alreadyPulled: [], hasRepos: false), .none, "sem a aba Repos não puxa")
        XCTAssertEqual(OpeningTab.decide(terminalOnScreen: false, pending: 0, ciProblems: [], alreadyPulled: [], hasRepos: true), .none)
    }

    func testABreakPullsReposOnceThenTheLastTabWins() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("pr-\(UUID().uuidString)")))
        shell.newNotch = { true }
        shell.ciAlerts = ReposNotchTests().source()          // build quebrado, conflito e comentário
        shell.selectTab(.terminals, music: .disabled)
        shell.applyOpeningTab(pending: 0, music: .disabled, hasRepos: true)
        XCTAssertEqual(shell.choice, .ci, "a quebra puxa para Repos")
        shell.selectTab(.terminals, music: .disabled)
        shell.applyOpeningTab(pending: 0, music: .disabled, hasRepos: true)
        XCTAssertEqual(shell.choice, .terminals, "já vista: abre onde você estava")
        shell.applyOpeningTab(pending: 1, music: .disabled, hasRepos: true)
        XCTAssertEqual(shell.choice, .views, "pedido de aprovação: Agentes")
        shell.newNotch = { false }
        shell.selectTab(.ci, music: .disabled)
        shell.applyOpeningTab(pending: 1, music: .disabled, hasRepos: true)
        XCTAssertEqual(shell.choice, .ci, "notch antigo: nada muda")
    }

    func testCommentsAndReadyDoNotCompeteForTheWing() {
        let src = ReposNotchTests().source()
        XCTAssertTrue(src.visibleAlerts.contains { $0.kind == .comments })
        XCTAssertFalse(src.alerts.contains { $0.id.hasSuffix(".comments") }, "comentário fica só no app")
    }
}

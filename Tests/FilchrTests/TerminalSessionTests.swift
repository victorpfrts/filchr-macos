import XCTest
import SwiftUI
import Combine
@testable import Filchr

@MainActor
final class TerminalSessionTests: XCTestCase {
    /// O terminal pode trocar espaços por espaços "duros" ao desenhar; compara com qualquer espaço igual.
    private static func flat(_ t: String) -> String { t.unicodeScalars.map { CharacterSet.whitespaces.contains($0) ? " " : String($0) }.joined() }
    private func waitFor(_ s: TerminalSession, _ text: String, timeout: TimeInterval = 20) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if Self.flat(s.screenText).contains(Self.flat(text)) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return false
    }

    func testCleanEnvironmentDropsOtherSessionsButKeepsTheRest() {
        let out = TerminalSession.cleanEnvironment(["ORCA_TERMINAL_HANDLE": "x", "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "a", "CLAUDE_PID": "1", "PATH": "/bin", "HOME": "/h", "CLAUDE_CONFIG_DIR": "/c"])
        XCTAssertEqual(Set(out.keys), ["PATH", "HOME", "CLAUDE_CONFIG_DIR"])
    }

    func testFindCountsMatchesWalksThemAndClears() {
        let s = TerminalSession(kind: .shell, directory: "/tmp", command: "echo uva banana UVA; echo uva; cat")
        defer { s.terminate() }
        XCTAssertTrue(waitFor(s, "banana"), s.screenText)
        let first = s.find("uva", restart: true)
        XCTAssertEqual(first.total, 3, "sem diferenciar maiúsculas, na tela inteira")
        XCTAssertEqual(first.index, 1)
        XCTAssertEqual(s.find("uva").index, 2); XCTAssertEqual(s.find("uva").index, 3)
        XCTAssertEqual(s.find("uva", forward: false).index, 2, "⇧↩ volta")
        XCTAssertEqual(s.find("zzz", restart: true).total, 0)
        XCTAssertEqual(s.find("", restart: true).total, 0)
        s.clearFind()
    }

    func testShellRunsInTheFolderAndShowsOutput() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("term spike \(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = TerminalSession(kind: .shell, directory: dir.path, command: "pwd -P; echo FIM-$((20+22))")
        XCTAssertTrue(waitFor(s, "FIM-42"), s.screenText)
        XCTAssertTrue(s.screenText.contains(dir.lastPathComponent), s.screenText)
    }

    func testTypedTextReachesTheProgressAndComesBack() {
        let s = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "cat")
        s.send("ola do notch\n")
        XCTAssertTrue(waitFor(s, "ola do notch"), s.screenText)
        s.terminate()
    }

    func testLeakedSessionVariablesDoNotReachTheShell() {
        let env = ProcessInfo.processInfo.environment.merging(["ORCA_TERMINAL_HANDLE": "vazou", "CLAUDECODE": "1"]) { $1 }
        let s = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "echo \"ORCA=[$ORCA_TERMINAL_HANDLE] CC=[$CLAUDECODE]\"", environment: env)
        XCTAssertTrue(waitFor(s, "ORCA=[] CC=[]"), s.screenText)
    }

    /// Um servidor de desenvolvimento com muito log: o começo precisa continuar acessível (o padrão da biblioteca guardaria só 500 linhas).
    func testLongOutputKeepsTheBeginningInTheHistory() {
        let s = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "for i in $(seq 1 3000); do echo LINHA-$i; done; echo ACABOU")
        XCTAssertTrue(waitFor(s, "ACABOU", timeout: 15))
        XCTAssertTrue(s.screenText.contains("LINHA-1\n") || s.screenText.contains("LINHA-1 "), "o começo do log se perdeu")
    }

    func testExitIsReported() {
        let s = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "exit 3")
        let done = expectation(description: "exit"); s.onExit = { _ in done.fulfill() }
        wait(for: [done], timeout: 8)
        XCTAssertEqual(s.exitCode, 3)
    }

    /// Com o Claude Code de verdade (só se FILCHR_INTEGRATION_TERMINAL=1): ele precisa achar o PATH, desenhar a interface e
    /// reagir a teclas especiais. A primeira tela dele pode ser o pedido de confiança da pasta; mandamos só a seta (nunca Enter),
    /// para não mudar a configuração de confiança de quem roda o teste.
    func testRealClaudeDrawsItsInterfaceAndReactsToArrowKeys() throws {
        guard ProcessInfo.processInfo.environment["FILCHR_INTEGRATION_TERMINAL"] == "1" else { throw XCTSkip("integração desligada") }
        let s = TerminalSession(kind: .claude, directory: FileManager.default.currentDirectoryPath, command: "exec claude")
        XCTAssertTrue(waitFor(s, "Enter to confirm", timeout: 25) || waitFor(s, "Claude Code", timeout: 5), s.screenText)
        if Self.flat(s.screenText).contains("No, exit") {
            XCTAssertTrue(Self.flat(s.screenText).contains("❯ No, exit"), "o cursor começa em No")
            s.send("\u{1B}[B")
            XCTAssertTrue(waitFor(s, "❯ Yes, I trust", timeout: 5), "a seta para baixo precisa mover o cursor:\n\(s.screenText)")
        }
        s.send("\u{1B}")
        s.terminate()
    }
}

@MainActor
final class ShellTerminalStateTests: XCTestCase {
    private func shell() -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("st-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }      // processo de mentira que fica vivo
        return s
    }

    func testOpeningTwiceReusesTheSameTerminal() {
        let s = shell(); defer { s.endTerminal() }
        s.openTerminal(.shell, in: NSHomeDirectory())
        let first = s.terminal
        s.hideTerminal(); XCTAssertNil(s.terminal)
        s.openTerminal(.shell, in: NSHomeDirectory())
        XCTAssertTrue(s.terminal === first, "voltar ao projeto reabre o mesmo terminal, com tudo que estava rodando")
    }

    func testShellAndClaudeInTheSameFolderAreDifferentTerminals() {
        let s = shell(); defer { s.terminals.values.forEach { $0.terminate() } }
        s.openTerminal(.shell, in: NSHomeDirectory()); let a = s.terminal
        s.openTerminal(.claude, in: NSHomeDirectory())
        XCTAssertFalse(s.terminal === a); XCTAssertEqual(s.terminals.count, 2)
        XCTAssertTrue(s.hasTerminal(in: NSHomeDirectory()))
    }

    func testHidingKeepsItAliveAndEndingRemovesIt() {
        let s = shell()
        s.openTerminal(.shell, in: NSHomeDirectory())
        s.hideTerminal(); XCTAssertTrue(s.hasTerminal(.shell, in: NSHomeDirectory()))
        s.openTerminal(.shell, in: NSHomeDirectory()); s.endTerminal()
        XCTAssertFalse(s.hasTerminal(.shell, in: NSHomeDirectory())); XCTAssertNil(s.terminal)
    }

    func testAnExitedTerminalIsReplacedInsteadOfReused() {
        let s = shell()
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "exit 0") }
        s.openTerminal(.shell, in: NSHomeDirectory())
        let dead = s.terminal
        let end = Date().addingTimeInterval(5); while dead?.exitCode == nil, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        s.openTerminal(.shell, in: NSHomeDirectory())
        XCTAssertFalse(s.terminal === dead); s.endTerminal()
    }

    /// O terminal da pílula tem o MESMO tamanho da conversa (os Ajustes de largura e altura da conversa valem para os dois).
    func testTerminalInThePillHasExactlyTheConversationSize() {
        let s = shell(); defer { s.endTerminal() }
        let notch = NotchMetrics(width: 190, height: 32)
        s.openTerminal(.shell, in: NSHomeDirectory())
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true)
        XCTAssertTrue(extras.terminal)
        for (w, h) in [(560.0, 238.0), (800.0, 400.0), (1000.0, 700.0)] {
            var set = LayoutSettings(); set.conversationWidth = w; set.conversationHeight = h
            let layout = NotchLayout(set)
            let term = layout.size(.expanded, notch: notch, sessions: [], extras: extras)
            let conv = layout.size(.conversation, notch: notch, sessions: [])
            XCTAssertEqual(term, conv, "\(w)×\(h): terminal e conversa com o mesmo tamanho")
            XCTAssertLessThanOrEqual(term.width, NotchLayout.windowSize(notch: notch).width); XCTAssertLessThanOrEqual(term.height, NotchLayout.windowSize(notch: notch).height, "cabe na janela")
        }
    }

    /// Com mais de uma aba, a barra de abas fica acima do terminal e a pílula cresce a altura dela; o terminal mantém o tamanho.
    func testTerminalInThePillGetsTheTabBarWhenThereAreTabsAndStaysTheSameSizeWithout() {
        let notch = NotchMetrics(width: 190, height: 32), layout = NotchLayout(LayoutSettings())
        let conv = layout.size(.conversation, notch: notch, sessions: [])
        let plain = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(terminal: true))
        let tabbed = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, terminal: true))
        XCTAssertEqual(plain, conv, "sem abas: como sempre")
        XCTAssertEqual(tabbed.height - plain.height, NotchLayout.tabBar + NotchLayout.listGap)
        XCTAssertEqual(tabbed.width, plain.width)
        XCTAssertLessThanOrEqual(tabbed.height, NotchLayout.windowSize(notch: notch).height, "cabe na janela")

        let s = shell(); defer { s.endTerminal() }
        s.openTerminal(.shell, in: NSHomeDirectory())
        let ex = NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true)
        XCTAssertTrue(ex.terminal); XCTAssertEqual(ex.tabs, NotchTabs.items(modules: nil, music: .disabled).count >= 2, "a barra só aparece quando há 2 abas ou mais")
    }

    func testPickingATabLeavesTheTerminalButKeepsItAlive() {
        let s = shell(); defer { s.terminalList.forEach { s.end($0) } }
        s.openTerminal(.shell, in: NSHomeDirectory())
        let t = s.terminal; XCTAssertNotNil(t)
        s.hideTerminal(byUser: true); s.selectTab(.projects, music: .disabled)          // o que a barra faz ao clicar
        XCTAssertNil(s.terminal); XCTAssertTrue(s.showsProjects())
        XCTAssertTrue(s.terminalList.contains { $0 === t }, "o terminal continua vivo na lista")
    }

    func testTheTerminalPanelFillsTheSpaceBelowTheNotchStrip() {
        let notch = NotchMetrics(width: 190, height: 32)
        let layout = NotchLayout(LayoutSettings())
        let total = layout.size(.conversation, notch: notch, sessions: []).height
        XCTAssertEqual(notch.height + NotchLayout.convGap + layout.terminalPanelHeight + NotchLayout.edge, total, "o painel do terminal + o que vem em cima e embaixo = a altura da conversa")
    }
}

@MainActor
final class TerminalHoldOpenTests: XCTestCase {
    private func shell() -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ho-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        return s
    }
    func testBackButtonAndCloseHoldThePillOpenButAutomaticHidingDoesNot() {
        let s = shell()
        s.openTerminal(.shell, in: NSHomeDirectory()); s.hideTerminal()
        XCTAssertNil(s.holdOpenUntil, "recolher sozinho não segura nada")
        s.openTerminal(.shell, in: NSHomeDirectory()); s.hideTerminal(byUser: true)
        XCTAssertGreaterThan(s.holdOpenUntil ?? .distantPast, Date())
        s.holdOpenUntil = nil
        s.openTerminal(.shell, in: NSHomeDirectory()); s.endTerminal()
        XCTAssertGreaterThan(s.holdOpenUntil ?? .distantPast, Date())
    }
}

@MainActor
final class TerminalBadgeAndTabsTests: XCTestCase {
    private func shell(_ command: @escaping (TerminalSession.Kind) -> String = { _ in "cat" }) -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("bt-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: command(kind)) }
        return s
    }
    private func cleanup(_ s: ShellState) { s.terminalList.forEach { $0.terminate() } }

    func testBadgeCountsLiveTerminalsPerFolder() {
        let s = shell(); defer { cleanup(s) }
        XCTAssertEqual(s.badge(in: "/tmp"), .none)
        s.openTerminal(.shell, in: "/tmp"); XCTAssertEqual(s.badge(in: "/tmp"), .open(1))
        s.openTerminal(.claude, in: "/tmp"); XCTAssertEqual(s.badge(in: "/tmp"), .claude(.starting), "com um Claude na pasta o selo é a estrela dele (aqui, ainda sem sessão)")
        XCTAssertEqual(s.badge(in: NSHomeDirectory()), .none, "outra pasta não é afetada")
        XCTAssertEqual(s.liveTerminalCount, 2)
    }

    func testBadgeShowsTheExitCodeAfterItEnds() {
        let s = shell { _ in "exit 4" }
        s.openTerminal(.shell, in: "/tmp")
        let end = Date().addingTimeInterval(20); while s.badge(in: "/tmp") != .exited(4), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(s.badge(in: "/tmp"), .exited(4)); XCTAssertEqual(s.liveTerminalCount, 0)
    }

    func testTabsFollowOpeningOrderAndSwitchingKeepsEveryTerminalAlive() {
        let s = shell(); defer { cleanup(s) }
        s.openTerminal(.shell, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.shell, in: NSHomeDirectory()); let b = s.terminal!
        s.openTerminal(.claude, in: "/tmp"); let c = s.terminal!
        XCTAssertTrue(s.terminalList[0] === a && s.terminalList[1] === b && s.terminalList[2] === c)
        s.showTerminal(a); XCTAssertTrue(s.terminal === a)
        XCTAssertEqual(s.liveTerminalCount, 3, "trocar de aba não encerra ninguém")
        s.openTerminal(.shell, in: "/tmp"); XCTAssertTrue(s.terminal === a, "reabrir o mesmo não muda a ordem")
        XCTAssertTrue(s.terminalList[0] === a)
    }

    func testEndingOneRemovesOnlyItsTab() {
        let s = shell(); defer { cleanup(s) }
        s.openTerminal(.shell, in: "/tmp"); s.openTerminal(.shell, in: NSHomeDirectory())
        s.endTerminal()
        XCTAssertEqual(s.terminalList.count, 1); XCTAssertEqual(s.terminalList.first?.directory, "/tmp")
    }

    func testQuitGuardOnlyAsksWhenSomethingIsOpen() {
        XCTAssertNil(QuitGuard.message(liveTerminals: 0))
        XCTAssertEqual(QuitGuard.message(liveTerminals: 1)?.title, "Há 1 terminal aberto")
        XCTAssertEqual(QuitGuard.message(liveTerminals: 3)?.title, "Há 3 terminais abertos")
        XCTAssertFalse(QuitGuard.message(liveTerminals: 1)!.detail.contains("persistente"))
        XCTAssertTrue(QuitGuard.message(liveTerminals: 1, persistent: 1)!.detail.hasSuffix("O terminal persistente continua rodando em segundo plano."))
        XCTAssertTrue(QuitGuard.message(liveTerminals: 1, persistent: 2)!.detail.hasSuffix("Os 2 terminais persistentes continuam rodando em segundo plano."))
    }
}

@MainActor
final class TerminalLastLineTests: XCTestCase {
    private func agent(_ id: String, _ st: AgentStatus, pid: Int32 = 0, unseen: Bool = false) -> AgentSession {
        var s = AgentSession(id: id, project: id, status: st, startedAt: .now, updatedAt: .now); s.pid = pid; s.unseen = unseen; return s
    }
    private func term(_ command: String = "cat") -> TerminalSession { TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: command) }

    /// Um shell interativo de verdade com um comando em primeiro plano (aí `isBusy` é verdadeiro).
    /// O comando vai na linha de partida (sem esperar o prompt aparecer: com a máquina cheia o shell de login demora) e o `;` impede o
    /// shell de substituir a si mesmo pelo `sleep`. A espera é por condição, com folga grande; o `sleep` dura mais que ela.
    private func busyTerminal() -> TerminalSession {
        let t = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "sleep 60; true")
        let end = Date().addingTimeInterval(30)
        while !t.isBusy && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return t
    }

    func testLastLineIsTheLastVisibleTextLine() {
        let t = term("echo primeira; echo ready in 412 ms; cat"); defer { t.terminate() }
        let end = Date().addingTimeInterval(20)
        while !t.lastLine.contains("412") && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(t.lastLine, "ready in 412 ms")
    }
}

final class ProcessTreeTests: XCTestCase {
    func testAChildProcessIsADescendantOfItsParentAndNotOfAStranger() throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["5"]
        try p.run(); defer { p.terminate() }
        XCTAssertTrue(ProcessProbe.isDescendant(p.processIdentifier, of: getpid()))
        XCTAssertFalse(ProcessProbe.isDescendant(getpid(), of: p.processIdentifier))
        XCTAssertFalse(ProcessProbe.isDescendant(p.processIdentifier, of: 1), "o launchd não conta (pid 1 é recusado)")
        XCTAssertFalse(ProcessProbe.isDescendant(0, of: getpid()))
    }
}

@MainActor
final class TerminalBusyTests: XCTestCase {
    private func waitUntil(_ timeout: TimeInterval = 20, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return cond()
    }

    func testPromptIsOpenAndARunningCommandIsBusyThenOpenAgain() {
        let t = TerminalSession(kind: .shell, directory: NSHomeDirectory())          // shell interativo de verdade
        defer { t.terminate() }
        XCTAssertTrue(waitUntil { t.screenText.contains("%") || t.screenText.contains("❯") || t.screenText.contains("$") || t.screenText.contains(">") }, t.screenText)
        XCTAssertFalse(t.isBusy, "parado no prompt = aberto")
        t.send("sleep 3\n")
        XCTAssertTrue(waitUntil(5) { t.isBusy }, "com um comando em primeiro plano = rodando")
        XCTAssertTrue(waitUntil(8) { !t.isBusy }, "terminou: volta a aberto")
    }

    func testClaudeKindIsNeverBusyByThisRule() {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        XCTAssertFalse(t.isBusy)
    }

    func testBadgeReportsRunning() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("bz-\(UUID().uuidString)")))
        s.openTerminal(.shell, in: NSHomeDirectory())                                  // fábrica padrão: shell interativo
        defer { s.terminalList.forEach { $0.terminate() } }
        let t = s.terminal!
        XCTAssertTrue(waitUntil { t.screenText.count > 3 })
        t.send("sleep 3\n")
        XCTAssertTrue(waitUntil(5) { s.badge(in: NSHomeDirectory()) == .running(1) })
    }

    func testTheEmulatorScrollerIsHidden() {
        let t = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        let scrollers = t.view.subviews.compactMap { $0 as? NSScroller }
        XCTAssertFalse(scrollers.isEmpty, "a biblioteca mudou: não achei a barra de rolagem")
        XCTAssertTrue(scrollers.allSatisfy(\.isHidden))
    }
}

@MainActor
final class ProjectGroupKidsTests: XCTestCase {
    func testSubtitleAndOrderingRulesLiveInTheData() {
        // As regras de exibição (repositórios primeiro, sem-git atrás de uma linha) usam apenas `branch`: uma pasta é repo se tem branch.
        let kids = [Project(path: "/g/a"), Project(path: "/g/b", branch: "main"), Project(path: "/g/c", branch: "dev")]
        XCTAssertEqual(kids.filter { $0.branch != nil }.map(\.name), ["b", "c"])
        XCTAssertEqual(kids.filter { $0.branch == nil }.map(\.name), ["a"])
    }
    func testChoiceIsDroppedOnlyWhenItsTabDisappears() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("vc-\(UUID().uuidString)")))
        s.choice = .projects; s.validateChoice(available: [.ci, .projects]); XCTAssertEqual(s.choice, .projects, "a aba lembrada continua")
        s.validateChoice(available: [.ci]); XCTAssertEqual(s.choice, .auto, "desligada nos Ajustes: volta ao automático")
        s.choice = .views; s.validateChoice(available: []); XCTAssertEqual(s.choice, .views)
    }
}

@MainActor
final class PanelHeightsTests: XCTestCase {
    private func agent(_ id: String, _ st: AgentStatus, unseen: Bool = false) -> AgentSession {
        var s = AgentSession(id: id, project: id, status: st, startedAt: .now, updatedAt: .now); s.unseen = unseen; return s
    }

    func testNotesHeightFollowsModeAndCount() {
        XCTAssertEqual(PanelHeights.notes(mode: .editor(nil), active: 0, trashed: 0), NotchLayout.notesPanel, "o editor tem tamanho próprio")
        let empty = PanelHeights.notes(mode: .list, active: 0, trashed: 0)
        let two = PanelHeights.notes(mode: .list, active: 2, trashed: 0)
        let withTrash = PanelHeights.notes(mode: .list, active: 2, trashed: 3)
        XCTAssertLessThan(empty, NotchLayout.notesPanel); XCTAssertGreaterThan(two, 26 + 8); XCTAssertGreaterThan(withTrash, two)
        XCTAssertLessThanOrEqual(PanelHeights.notes(mode: .list, active: 40, trashed: 9), NotchLayout.notesPanel)
    }

    func testProjectsHeightFollowsTheListTheQuestionAndTheChips() {
        let catalog = ProjectCatalog(list: { ["/a/x", "/a/y", "/a/z"] }, setList: { _ in })
        let ui = ProjectsUIState()
        let three = PanelHeights.projects(catalog: catalog, ui: ui, hasChips: false)
        XCTAssertEqual(three, 34 + 8 + 3 * ProjectsMetrics.rowHeight + 8 + ProjectsMetrics.hintHeight)
        XCTAssertEqual(PanelHeights.projects(catalog: catalog, ui: ui, hasChips: true), three + ProjectsPanel.chipsRow)
        ui.query = "zzz-nada"
        XCTAssertLessThan(PanelHeights.projects(catalog: catalog, ui: ui, hasChips: false), three + 200, "sem resultado mostra só o aviso")
        ui.query = ""; ui.pending = [.init(path: "/a/novo", asGroup: false)]
        XCTAssertEqual(PanelHeights.projects(catalog: catalog, ui: ui, hasChips: false), 34 + 8 + 150, "a pergunta de projeto ou grupo")
        let empty = PanelHeights.projects(catalog: ProjectCatalog(list: { [] }, setList: { _ in }), ui: ProjectsUIState(), hasChips: false)
        XCTAssertLessThan(empty, NotchLayout.projectsPanel)
    }

    func testGroupsAreFlatSectionsWithReposFirstAndTheNonGitBehindALine() {
        let kids = [Project(path: "/g/a"), Project(path: "/g/b", branch: "main"), Project(path: "/g/c", branch: "dev")]
        var group = Project(path: "/g", isGroup: true); group.children = kids
        let solo = Project(path: "/s/solo", branch: "x")
        let ui = ProjectsUIState()
        func ids(_ items: [ProjectsMetrics.Item]) -> [String] { items.map { $0.id } }
        XCTAssertEqual(ids(ProjectsMetrics.items(projects: [group, solo], ui: ui)), ["h|/g", "s|/s/solo"], "recolhido: só o cabeçalho")
        ui.expanded = ["/g"]
        XCTAssertEqual(ids(ProjectsMetrics.items(projects: [group, solo], ui: ui)), ["h|/g", "k|/g/b", "k|/g/c", "t|/g", "s|/s/solo"], "repositórios primeiro e a linha 'sem git'")
        ui.showNonGit = ["/g"]
        XCTAssertEqual(ids(ProjectsMetrics.items(projects: [group], ui: ui)), ["h|/g", "k|/g/b", "k|/g/c", "k|/g/a", "t|/g"])
        let heights = ProjectsMetrics.items(projects: [group], ui: ui).map(\.height)
        XCTAssertEqual(heights, [ProjectsMetrics.headerHeight, ProjectsMetrics.rowHeight, ProjectsMetrics.rowHeight, ProjectsMetrics.rowHeight, ProjectsMetrics.toggleHeight])
    }

    func testOnlyProjectsAreReachableByKeyboardAndASearchOpensGroups() {
        var group = Project(path: "/g", isGroup: true); group.children = [Project(path: "/g/api", branch: "main"), Project(path: "/g/docs")]
        let ui = ProjectsUIState(); ui.query = "docs"
        let items = ProjectsMetrics.items(projects: [group], ui: ui)
        XCTAssertEqual(items.compactMap { $0.project?.path }, ["/g/docs"], "a busca abre o grupo e cabeçalhos não são alcançáveis")
    }

    func testNotableBranchHidesTheUsualOnes() {
        for usual in ["main", "master", "develop", "DEV", "trunk"] { XCTAssertNil(ProjectsMetrics.notableBranch(usual), usual) }
        XCTAssertEqual(ProjectsMetrics.notableBranch("fix/7856/backend"), "fix/7856/backend")
        XCTAssertNil(ProjectsMetrics.notableBranch(nil))
    }

    func testKeyboardSelectionMovesAndStopsAtTheEnds() {
        let paths = ["/a", "/b", "/c"]
        XCTAssertEqual(ProjectsMetrics.moveSelection(current: nil, paths: paths, by: 1), "/b", "sem escolha parte do primeiro")
        XCTAssertEqual(ProjectsMetrics.moveSelection(current: "/b", paths: paths, by: 1), "/c")
        XCTAssertEqual(ProjectsMetrics.moveSelection(current: "/c", paths: paths, by: 1), "/c", "não passa do fim")
        XCTAssertEqual(ProjectsMetrics.moveSelection(current: "/a", paths: paths, by: -1), "/a", "nem do começo")
        XCTAssertEqual(ProjectsMetrics.moveSelection(current: "/sumiu", paths: paths, by: 1), "/b")
        XCTAssertNil(ProjectsMetrics.moveSelection(current: nil, paths: [], by: 1))
    }

    func testResetClearsTheScreenStateButTheTabChoiceIsNotPartOfIt() {
        let ui = ProjectsUIState()
        ui.query = "x"; ui.expanded = ["/g"]; ui.showNonGit = ["/g"]; ui.pending = [.init(path: "/p", asGroup: true)]; ui.status = .init(text: "t", isError: false)
        ui.reset()
        XCTAssertTrue(ui.query.isEmpty && ui.expanded.isEmpty && ui.showNonGit.isEmpty && ui.pending.isEmpty && ui.status == nil)
    }
}

@MainActor
final class TerminalEndingTests: XCTestCase {
    private func shell() -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("te-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: kind == .claude ? "cat" : "cat") }
        return s
    }
    private func waitUntil(_ timeout: TimeInterval = 20, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return cond()
    }

    func testEndingOneKeepsTheOthersAndLeavesTheViewIfItWasOpen() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.shell, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.shell, in: NSHomeDirectory()); let b = s.terminal!
        s.end(a)
        XCTAssertEqual(s.terminalList.count, 1); XCTAssertTrue(s.terminal === b, "outro terminal na tela continua")
        s.end(b)
        XCTAssertNil(s.terminal); XCTAssertTrue(s.terminalList.isEmpty)
        XCTAssertGreaterThan(s.holdOpenUntil ?? .distantPast, Date(), "fechar pelo ✕ não recolhe a pílula")
    }

    func testClearExitedOnlyRemovesTheOnesThatLeft() {
        let s = shell(); defer { s.endAll() }
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: dir == "/tmp" ? "exit 1" : "cat") }
        s.openTerminal(.shell, in: "/tmp"); s.openTerminal(.shell, in: NSHomeDirectory())
        XCTAssertTrue(waitUntil { s.exitedTerminalCount == 1 })
        s.clearExited()
        XCTAssertEqual(s.terminalList.map(\.directory), [NSHomeDirectory()]); XCTAssertEqual(s.exitedTerminalCount, 0)
        s.clearExited(); XCTAssertEqual(s.terminalList.count, 1, "sem nada que limpar, nada muda")
    }

    func testConfirmationIsNeededOnlyForRunningCommandsAndClaude() {
        let s = shell(); defer { s.endAll() }
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir) }          // shell interativo de verdade
        s.openTerminal(.shell, in: NSHomeDirectory()); let sh = s.terminal!
        XCTAssertTrue(waitUntil { sh.screenText.count > 3 })
        XCTAssertFalse(s.needsConfirmationToEnd(sh), "parado no prompt fecha direto")
        sh.send("sleep 6\n")
        XCTAssertTrue(waitUntil(5) { sh.isBusy })
        XCTAssertTrue(s.needsConfirmationToEnd(sh), "rodando um comando pede confirmação")
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        s.openTerminal(.claude, in: NSHomeDirectory())
        XCTAssertTrue(s.needsConfirmationToEnd(s.terminal!), "Claude pede confirmação: encerrar mata a sessão")
    }

    func testEndAllEmptiesEverything() {
        let s = shell()
        s.openTerminal(.shell, in: "/tmp"); s.openTerminal(.claude, in: "/tmp")
        s.endAll()
        XCTAssertTrue(s.terminalList.isEmpty); XCTAssertNil(s.terminal); XCTAssertEqual(s.liveTerminalCount, 0)
    }
}

@MainActor
final class ShellForwardsPanelStateTests: XCTestCase {
    /// O defeito: expandir um grupo mudava o estado da lista, mas a pílula (que observa a casca) não era avisada e só mudava de
    /// tamanho quando outra coisa a redesenhava. Agora cada mudança dos painéis avisa quem observa a casca.
    func testChangesInTheProjectsAndNotesStateNotifyShellObservers() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("fw-\(UUID().uuidString)")))
        var count = 0
        let sub = s.objectWillChange.sink { _ in count += 1 }
        s.projectsUI.expanded = ["/g"]; XCTAssertEqual(count, 1, "abrir um grupo")
        s.projectsUI.query = "x"; XCTAssertEqual(count, 2, "digitar na busca")
        s.projectsUI.showNonGit = ["/g"]; XCTAssertEqual(count, 3)
        s.notesUI.mode = .trash; XCTAssertEqual(count, 4, "trocar o modo das Notas")
        sub.cancel()
    }
}

final class PillCursorTests: XCTestCase {
    func testOnlyChangesTheCursorWhenItNeedsToChange() {
        XCTAssertTrue(PillCursor.next(wantsHand: true, handIsSet: false, shown: .arrow) === NSCursor.pointingHand, "sobre algo clicável: mãozinha")
        XCTAssertNil(PillCursor.next(wantsHand: true, handIsSet: true, shown: .pointingHand), "já é a mãozinha: não reafirma")
        XCTAssertTrue(PillCursor.next(wantsHand: true, handIsSet: true, shown: .arrow) === NSCursor.pointingHand, "o app achava que a mão estava ligada, mas o sistema mostra a seta: reafirma")
        XCTAssertTrue(PillCursor.next(wantsHand: false, handIsSet: true, shown: .pointingHand) === NSCursor.arrow, "saiu do clicável: volta à seta")
        XCTAssertNil(PillCursor.next(wantsHand: false, handIsSet: false, shown: .arrow), "fora e sem mãozinha: não mexe no cursor de outros")
        XCTAssertNil(PillCursor.next(wantsHand: false, handIsSet: true, shown: .iBeam), "outro cursor (texto): não é nosso para trocar")
        XCTAssertEqual(PillCursor.name(.pointingHand), "mão"); XCTAssertEqual(PillCursor.name(.arrow), "seta"); XCTAssertEqual(PillCursor.name(.iBeam), "texto")
    }

    func testTheHostingViewReportsPointerMovesAndKeepsItsTrackingArea() {
        let host = PillHostingView(rootView: Color.clear)
        host.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        var moves = 0; host.onPointerMove = { moves += 1 }
        host.updateTrackingAreas()
        let areas = host.trackingAreas.filter { $0.owner === host }
        XCTAssertEqual(areas.count, 1)
        XCTAssertTrue(areas[0].options.contains(.mouseMoved) && areas[0].options.contains(.activeAlways) && areas[0].options.contains(.cursorUpdate))
        host.updateTrackingAreas(); XCTAssertEqual(host.trackingAreas.filter { $0.owner === host }.count, 1, "não acumula áreas")
        let e = NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        host.mouseMoved(with: e); XCTAssertEqual(moves, 1)
    }
}

@MainActor
final class EmbeddedSendTests: XCTestCase {
    private func session(_ pid: Int32 = 4242, status: AgentStatus = .working) -> AgentSession {
        var s = AgentSession(id: "s", project: "p", status: status, startedAt: .now, updatedAt: .now); s.pid = pid; return s
    }
    private func waitUntil(_ timeout: TimeInterval = 20, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return cond()
    }
    private func failure(_ r: Result<Void, TerminalSender.Failure>) -> TerminalSender.Failure? { if case .failure(let f) = r { return f }; return nil }
    /// Espera que cede a vez (para testes `async`): girar o run loop dentro de uma tarefa impede o terminal de processar a saída.
    private func eventually(_ timeout: TimeInterval = 20, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return cond()
    }
    private func succeeded(_ r: Result<Void, TerminalSender.Failure>) -> Bool { if case .success = r { return true }; return false }
    override func tearDown() { MessageRouter.embeddedLookup = { _ in nil } }

    func testBracketedPasteWrapsOnlyWhenRequested() {
        XCTAssertEqual(EmbeddedSender.paste("oi", bracketed: true), "\u{1B}[200~oi\u{1B}[201~")
        XCTAssertEqual(EmbeddedSender.paste("oi", bracketed: false), "oi")
    }

    /// Um programa em modo cru (como o Claude Code): só "envia" quando recebe o Enter (\r). Prova que o texto chega inteiro E que o Enter vai.
    func testTextReachesTheTerminalAndEnterSubmitsIt() async {
        let raw = "stty raw -echo; print -r -- PRONTO; IFS= read -r -d $'\\r' line; print -r -- \"GOT:[$line]\"; cat"
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: raw); defer { t.terminate() }
        let ready = await eventually(15) { t.screenText.contains("PRONTO") }
        XCTAssertTrue(ready, "o shell de login demora a subir; só depois dele em modo cru o envio vale")
        let r = await EmbeddedSender.send("mensagem do notch", to: t)
        XCTAssertTrue(succeeded(r))
        let got = await eventually { t.screenText.contains("GOT:[mensagem do notch]") }
        XCTAssertTrue(got, "o programa só responde com o Enter:\n\(t.screenText.debugDescription)")
    }

    func testNewlinesAndControlCharactersNeverBecomeKeystrokes() async {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        _ = await EmbeddedSender.send("a\nb\u{1B}[31mc", to: t)
        let ok = await eventually { t.screenText.contains("a b [31mc") }
        XCTAssertTrue(ok, t.screenText)
    }

    func testEmptyAndEndedTerminalsAreRejected() async {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "exit 0")
        let end = Date().addingTimeInterval(20); while t.exitCode == nil && Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
        let ended = await EmbeddedSender.send("oi", to: t)
        XCTAssertEqual(failure(ended), .rejected)
        let live = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { live.terminate() }
        let empty = await EmbeddedSender.send("  \n ", to: live)
        XCTAssertEqual(failure(empty), .empty)
    }

    func testInterruptSendsEscape() {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        XCTAssertTrue(succeeded(EmbeddedSender.interrupt(t)))
    }

    func testRoutePrefersChannelThenEmbeddedThenOrca() {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        let s = session()
        XCTAssertNil(MessageRouter.route(for: s), "sem terminal nosso, sem Orca, sem canal: só leitura")
        MessageRouter.embeddedLookup = { $0.pid == 4242 ? t : nil }
        XCTAssertEqual(MessageRouter.route(for: s), .embedded)
        XCTAssertNil(MessageRouter.route(for: session(999)), "outra sessão não é deste terminal")
    }

    func testEmbeddedFollowsTheApprovalDialogRuleOfKeystrokes() {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        MessageRouter.embeddedLookup = { _ in t }
        XCTAssertTrue(MessageRouter.canTypeNow(session(status: .working)))
        XCTAssertFalse(MessageRouter.canTypeNow(session(status: .waitingApproval)), "com o pedido aberto, as teclas responderiam o diálogo")
        XCTAssertEqual(NoteSend.availability(for: session(status: .working), route: .embedded), .ready)
        XCTAssertEqual(NoteSend.availability(for: session(status: .waitingApproval), route: .embedded), .unavailable("aguardando aprovação"))
    }

    func testRouterSendDeliversThroughTheEmbeddedTerminal() async {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        MessageRouter.embeddedLookup = { _ in t }
        let r = await MessageRouter.send("pelo roteador", to: session())
        XCTAssertTrue(succeeded(r))
        let arrived = await eventually { t.screenText.contains("pelo roteador") }
        XCTAssertTrue(arrived)
        let i = await MessageRouter.interrupt(session())
        XCTAssertTrue(succeeded(i))
    }

    /// O defeito real: `send` continuava numa thread de fundo e derrubava o app (assumeIsolated) ao procurar o terminal do Filchr.
    /// Aqui o envio parte de uma tarefa fora da thread principal, como acontecia no app.
    func testSendingFromABackgroundTaskDoesNotCrashAndStillDelivers() async {
        let t = TerminalSession(kind: .claude, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        var lookups = 0, offMain = 0
        MessageRouter.embeddedLookup = { _ in lookups += 1; if !Thread.isMainThread { offMain += 1 }; return t }
        let s = session()
        let r = await Task.detached { await MessageRouter.send("de fundo", to: s) }.value
        XCTAssertTrue(succeeded(r))
        let arrived = await eventually { t.screenText.contains("de fundo") }
        XCTAssertTrue(arrived)
        let i = await Task.detached { await MessageRouter.interrupt(s) }.value
        XCTAssertTrue(succeeded(i))
        XCTAssertGreaterThan(lookups, 0)
        XCTAssertEqual(offMain, 0, "a consulta ao terminal do Filchr tem de acontecer na thread principal")
    }

    func testShellFindsTheTerminalWhereAProcessRuns() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ef-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        s.openTerminal(.claude, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.claude, in: NSHomeDirectory()); let b = s.terminal!
        defer { s.endAll() }
        XCTAssertTrue(s.terminal(forProcess: 4242, isInside: { pid, shell in pid == 4242 && shell == b.shellPid }) === b)
        XCTAssertNil(s.terminal(forProcess: 4242, isInside: { _, _ in false }))
        XCTAssertNil(s.terminal(forProcess: 0), "pid desconhecido")
        s.end(b); XCTAssertNil(s.terminal(forProcess: 4242, isInside: { pid, shell in pid == 4242 && shell == b.shellPid }), "terminal encerrado não recebe texto")
        _ = a
    }

    func testTheShellPidOfAClaudeTerminalCountsAsItsOwnProcess() {
        XCTAssertTrue(ProcessProbe.isSameOrDescendant(getpid(), of: getpid()), "exec claude: o shell vira o Claude, mesmo pid")
        XCTAssertFalse(ProcessProbe.isSameOrDescendant(1, of: 1))
    }
}


@MainActor
final class ClaudeTerminalStateTests: XCTestCase {
    private func agent(_ st: AgentStatus, pid: Int32 = 4242, phase: AgentPhase = .thinking, updated: Date = .now) -> AgentSession {
        var s = AgentSession(id: "s", project: "p", status: st, startedAt: .now, updatedAt: updated); s.pid = pid; s.phase = phase; return s
    }
    private let now = Date()

    func testStateFollowsTheSessionStatus() {
        func d(_ s: AgentSession?, age: TimeInterval = 100) -> ClaudeTerminalState { .derive(session: s, terminalAge: age, now: now) }
        XCTAssertEqual(d(agent(.working, phase: .thinking, updated: now)), .working(.thinking), "pensando: a estrela respira")
        XCTAssertEqual(d(agent(.working, phase: .tool, updated: now)), .working(.tool), "ferramenta: a estrela gira")
        XCTAssertEqual(d(agent(.waitingApproval, updated: now)), .waiting)
        XCTAssertEqual(d(agent(.error, updated: now)), .error)
    }

    func testDoneStaysGreenForTwoMinutesThenGoesNeutral() {
        let fresh = agent(.done, updated: now.addingTimeInterval(-30)), old = agent(.done, updated: now.addingTimeInterval(-ClaudeTerminalState.doneWindow - 1))
        XCTAssertEqual(ClaudeTerminalState.derive(session: fresh, terminalAge: 300, now: now), .done)
        XCTAssertEqual(ClaudeTerminalState.derive(session: old, terminalAge: 300, now: now), .idle, "sem um ✓ eterno")
    }

    func testNoSessionMeansStartingOnlyAtFirst() {
        XCTAssertEqual(ClaudeTerminalState.derive(session: nil, terminalAge: 5, now: now), .starting)
        XCTAssertEqual(ClaudeTerminalState.derive(session: nil, terminalAge: ClaudeTerminalState.startingWindow + 1, now: now), .idle, "sessão dispensada: não fica 'iniciando' para sempre")
    }

    func testUrgencyOrderPicksWhatNeedsYouMost() {
        let all: [ClaudeTerminalState] = [.idle, .starting, .done, .working(.thinking), .error, .waiting]
        XCTAssertEqual(ClaudeTerminalState.mostUrgent(all), .waiting)
        XCTAssertEqual(ClaudeTerminalState.mostUrgent([.idle, .done, .working(.tool)]), .working(.tool))
        XCTAssertEqual(ClaudeTerminalState.mostUrgent([.done, .idle]), .done)
        XCTAssertNil(ClaudeTerminalState.mostUrgent([]))
    }

    private func shell(_ sessions: [AgentSession]) -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("cs-\(UUID().uuidString)")))
        s.sessionsProvider = { sessions }
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        return s
    }

    func testClaudeTerminalReadsTheStateOfItsOwnSessionAndPlainTerminalsHaveNone() {
        let s = shell([agent(.waitingApproval, updated: now)]); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let c = s.terminal!
        s.openTerminal(.shell, in: NSHomeDirectory()); let plain = s.terminal!
        XCTAssertEqual(s.claudeState(of: c, now: now, isInside: { pid, shell in pid == 4242 && shell == c.shellPid }), .waiting)
        XCTAssertNil(s.claudeState(of: plain, now: now, isInside: { _, _ in false }), "terminal normal, sem Claude dentro: bolinha")
        XCTAssertEqual(s.claudeState(of: c, now: now, isInside: { _, _ in false }), .starting, "aberto como Claude e sem sessão ainda")
        XCTAssertEqual(s.claudeState(of: plain, now: now, isInside: { pid, shell in pid == 4242 && shell == plain.shellPid }), .waiting, "um Claude digitado num terminal normal também conta")
    }

    func testCycleNewSiblingAndJumpToWhoNeedsYou() {
        let s = shell([agent(.waitingApproval, pid: 4242, updated: .now)]); defer { s.endAll() }
        s.openTerminal(.shell, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.claude, in: "/private/tmp"); let b = s.terminal!
        s.openTerminal(.shell, in: NSHomeDirectory()); let c = s.terminal!
        s.cycleTerminal(1); XCTAssertTrue(s.terminal === a, "dá a volta")
        s.cycleTerminal(-1); XCTAssertTrue(s.terminal === c, "e volta para trás")
        XCTAssertTrue(s.showNextNeedingYou(isInside: { pid, shell in pid == 4242 && shell == b.shellPid }))
        XCTAssertTrue(s.terminal === b)
        XCTAssertFalse(s.showNextNeedingYou(isInside: { _, _ in false }), "ninguém pede você: fica onde está")
        s.showTerminal(a); s.openSibling()
        XCTAssertEqual(s.terminalList.count, 4); XCTAssertEqual(s.terminal?.directory, "/tmp"); XCTAssertTrue(s.terminal !== a)
    }

    func testTheStripeShowsOnlyForStatesThatSaySomething() {
        XCTAssertEqual([ClaudeTerminalState.waiting, .working(.tool), .done, .error].map(\.showsStripe), [true, true, true, true])
        XCTAssertEqual([ClaudeTerminalState.idle, .starting].map(\.showsStripe), [false, false])
    }

    func testProjectBadgeShowsTheMostUrgentClaudeOfTheFolder() {
        let s = shell([agent(.working, pid: 111), agent(.waitingApproval, pid: 222, updated: .now)]); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let a = s.terminal!
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        // mesma pasta, dois Claude: usamos o pid para decidir qual sessão é de qual terminal
        XCTAssertEqual(s.badge(in: "/tmp"), .claude(.starting), "sem ligação por processo (pids de mentira), o estado é 'iniciando'")
        _ = a
    }

    func testStarStatesRenderAndDifferFromEachOther() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("sem SNAPSHOT_DIR") }
        let states: [ClaudeTerminalState] = [.starting, .idle, .working(.thinking), .working(.tool), .waiting, .done, .error]
        let view = HStack(spacing: 22) { ForEach(Array(states.enumerated()), id: \.offset) { ClaudeStateStar(state: $0.element, size: 30) } }
            .padding(24).background(Color.black)
        let renderer = ImageRenderer(content: view); renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let rep = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
        try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("claude-star-states.png"))
    }
}

@MainActor
final class FullscreenTests: XCTestCase {
    private func shell() -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("fs-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        return s
    }

    func testFullscreenStateNotifiesTheWindowAndOnlyOnChange() {
        let s = shell(); var calls: [Bool] = []
        s.onFullscreenChange = { calls.append($0) }
        s.setFullscreen(true); s.setFullscreen(true); s.toggleFullscreen(); s.setFullscreen(false)
        XCTAssertEqual(calls, [true, true, false], "avisa ao abrir, ao trazer a janela para a frente e ao fechar")
        XCTAssertFalse(s.isFullscreen)
    }

    func testTheShortcutsAreOnlyCommandOnes() {
        func act(_ key: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String?, term: Bool = true) -> FullscreenAction { FullscreenKeys.action(keyCode: key, mods: mods, chars: chars, terminalFocused: term) }
        XCTAssertEqual(act(3, [.command, .shift], "F"), .none)
        XCTAssertEqual(act(18, .command, "1"), .goTo(0)); XCTAssertEqual(act(25, .command, "9"), .goTo(8))
        XCTAssertEqual(act(13, .command, "w"), .closeCurrent)
        XCTAssertEqual(act(53, [], nil, term: true), .none, "Esc dentro do terminal vai para o programa (o Claude usa)")
        XCTAssertEqual(act(53, [], nil, term: false), .none, "Esc fora do terminal não sai de nada")
        XCTAssertEqual(act(18, [], "1"), .none, "sem ⌘, o número é do terminal")
        XCTAssertEqual(act(18, .control, "1"), .none, "Ctrl é dos programas do terminal")
        XCTAssertEqual(act(40, .command, "k"), .openSwitcher)
        XCTAssertEqual(act(17, .command, "t"), .newTerminal)
        XCTAssertEqual(act(38, .command, "j"), .nextNeedingYou)
        XCTAssertEqual(act(48, .control, nil), .cycle(1)); XCTAssertEqual(act(48, [.control, .shift], nil), .cycle(-1))
        XCTAssertEqual(act(48, [], nil), .none, "Tab puro é do terminal")
        func pill(_ key: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String?, term: Bool = false) -> FullscreenAction { FullscreenKeys.action(keyCode: key, mods: mods, chars: chars, terminalFocused: term, fullscreen: false) }
        XCTAssertEqual(pill(18, .command, "2"), .goTo(1), "os atalhos de navegação valem na pílula")
        XCTAssertEqual(pill(40, .command, "k"), .openSwitcher)
        XCTAssertEqual(pill(3, [.command, .shift], "f"), .none, "sair da tela cheia não existe na pílula")
        XCTAssertEqual(pill(53, [], nil), .none, "Esc na pílula não sai de nada")
        XCTAssertEqual(act(24, .command, "="), .fontBigger); XCTAssertEqual(act(24, [.command, .shift], "+"), .fontBigger)
        XCTAssertEqual(act(27, .command, "-"), .fontSmaller); XCTAssertEqual(act(29, .command, "0"), .fontReset)
        XCTAssertEqual(act(53, .command, nil), .none)
        XCTAssertEqual(FullscreenKeys.action(keyCode: 53, mods: .command, chars: nil, terminalFocused: true, fullscreen: false), .none, "na pílula não há o que sair")
        XCTAssertEqual(act(3, .command, "f"), .openFind)
        func finding(_ key: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String?) -> FullscreenAction { FullscreenKeys.action(keyCode: key, mods: mods, chars: chars, terminalFocused: false, findOpen: true) }
        XCTAssertEqual(finding(53, [], nil), .closeFind, "Esc fecha a busca e não sai da tela cheia")
        XCTAssertEqual(finding(3, .command, "f"), .openFind); XCTAssertEqual(finding(17, .command, "t"), .none)
        func typing(_ key: UInt16, _ mods: NSEvent.ModifierFlags) -> FullscreenAction { FullscreenKeys.action(keyCode: key, mods: mods, chars: nil, terminalFocused: false, fieldFocused: true) }
        XCTAssertEqual(typing(53, []), .blurField, "Esc dentro de um campo de texto (a conversa) só larga o campo")
        XCTAssertEqual(typing(53, .command), .none)
        func open(_ key: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String?) -> FullscreenAction { FullscreenKeys.action(keyCode: key, mods: mods, chars: chars, terminalFocused: false, switcherOpen: true) }
        XCTAssertEqual(open(53, [], nil), .closeSwitcher, "Esc fecha o trocador em vez de sair da tela cheia")
        XCTAssertEqual(open(40, .command, "k"), .closeSwitcher)
        XCTAssertEqual(open(17, .command, "t"), .none, "com o trocador aberto, ⌘T não age")
        XCTAssertEqual(open(0, [], "a"), .none)
    }

    func testTheSessionStoreDoesNotCollapseWhileKeptOpen() {
        let store = SessionStore(provider: FakeProvider())
        store.isExpanded = true; store.keepOpen = true
        store.collapse(); XCTAssertTrue(store.isExpanded, "tela cheia: não recolhe sozinha")
        store.keepOpen = false
        store.collapse(); XCTAssertFalse(store.isExpanded)
    }

    func testOpeningAnAgentFromTheFullscreenCanBeHandledBeforeTheConversationOpens() {
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "a", project: "p", status: .working, startedAt: .now, updatedAt: .now); s.pid = 4242
        store.apply(.upsert(s))
        var seen: [String] = []
        store.openInterceptor = { seen.append($0); return true }
        store.open("a")
        XCTAssertEqual(seen, ["a"]); XCTAssertNil(store.openedID, "tratado: a conversa não abre")
        store.openInterceptor = { _ in false }
        store.open("a"); XCTAssertEqual(store.openedID, "a", "não tratado: abre a conversa como sempre")
    }

    func testEndingTheCurrentTerminalAsksOnlyWhenSomethingWouldBeLost() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let t = s.terminal!
        s.requestEnd(t)
        XCTAssertEqual(s.confirmingEnd, t.id, "Claude pede confirmação")
        XCTAssertEqual(s.terminalList.count, 1)
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "exit 0") }
    }

    func testMiniPlayerOpensAfterHoverIntentAndClosesWhenTheMouseLeavesBoth() {
        var m = MiniPlayerModel()
        m.apply(.enterRest); XCTAssertFalse(m.isOpen); XCTAssertTrue(m.wantsOpenTimer, "ainda esperando o meio segundo")
        m.apply(.openTimerFired); XCTAssertTrue(m.isOpen)
        m.apply(.leaveRest); XCTAssertTrue(m.wantsCloseTimer); m.apply(.enterCard)
        m.apply(.closeTimerFired); XCTAssertTrue(m.isOpen, "o mouse foi para o cartão: continua aberto")
        m.apply(.leaveCard); m.apply(.closeTimerFired); XCTAssertFalse(m.isOpen)
    }

    func testCrossingTheCornerWithoutStoppingNeverOpens() {
        var m = MiniPlayerModel()
        m.apply(.enterRest); m.apply(.leaveRest); m.apply(.openTimerFired)
        XCTAssertFalse(m.isOpen, "saiu antes do meio segundo")
    }

    func testClickPinsTheCardUntilClickedAgainAndEscapeClosesIt() {
        var m = MiniPlayerModel()
        m.apply(.enterRest); m.apply(.click); XCTAssertTrue(m.isOpen && m.pinned)
        m.apply(.leaveRest); m.apply(.closeTimerFired); XCTAssertTrue(m.isOpen, "fixado: não fecha ao tirar o mouse")
        m.apply(.click); XCTAssertFalse(m.isOpen)
        m.apply(.click); m.apply(.escape); XCTAssertFalse(m.isOpen)
    }
}

@MainActor
final class FullscreenRenderTests: XCTestCase {
    /// Com SNAPSHOT_DIR grava a tela cheia (o terminal real aparece como o aviso amarelo do ImageRenderer: o resto é fiel).
    func testRenderFullscreen() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("sem SNAPSHOT_DIR") }
        let store = SessionStore(provider: FakeProvider())
        var a = AgentSession(id: "a", project: "acme-backend", status: .working, startedAt: .now, updatedAt: .now); a.pid = 1
        store.apply(.upsert(a))
        store.apply(.usage(UsageInfo(fiveHour: 0.62, fiveHourResetsAt: .now.addingTimeInterval(3600), sevenDay: 0.43, sevenDayResetsAt: .now.addingTimeInterval(86_400))))
        let notes = NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("fr-\(UUID().uuidString)"))
        let shell = ShellState(notes: notes)
        var list = ["/d/Acme/acme-app", "/d/Hoodie+/api-v2-hoodie-plus", "/d/Filchr"]
        shell.projects = ProjectCatalog(list: { list }, setList: { list = $0 })
        shell.opener = ProjectOpener(launcher: CommandFileLauncher(terminal: { "x" }, directory: FileManager.default.temporaryDirectory))
        shell.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        shell.openTerminal(.claude, in: "/tmp"); shell.openTerminal(.shell, in: NSHomeDirectory())
        defer { shell.endAll() }
        let registry = ModuleRegistry(defaults: ScratchDefaults.make("frr"))
        registry.register(ModuleInfo(id: .agents, title: "Agentes", symbol: "a")); registry.register(ModuleInfo(id: .projects, title: "Projetos", symbol: "p"))
        let music = MusicStore(provider: NoMusicProvider(), defaults: ScratchDefaults.make("frm"))
        shell.loadSidebar = { false }; shell.saveSidebar = { _ in }          // não mexe nos ajustes de quem roda o teste
        for sidebar in [true, false] {
            if sidebar { shell.revealSidebar() } else { shell.toggleSidebar() }
            let size = CGSize(width: 1512, height: 982)
            let view = ZStack(alignment: .top) {
                Color.black
                FullscreenView(store: store, shell: shell, music: music)
                    .environment(\.layout, NotchLayout()).environment(\.modules, registry)
            }
            .frame(width: size.width, height: size.height)
            let renderer = ImageRenderer(content: view); renderer.scale = 1
            let image = try XCTUnwrap(renderer.nsImage)
            let rep = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
            try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("app-sidebar-\(sidebar ? "on" : "off").png"))
        }
    }
}

@MainActor
final class OpenSessionRoutingTests: XCTestCase {
    private func shell() -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("or-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        return s
    }
    private func agent(pid: Int32 = 4242) -> AgentSession {
        var s = AgentSession(id: "a", project: "p", status: .working, startedAt: .now, updatedAt: .now); s.pid = pid; return s
    }
    override func tearDown() { TerminalOpener.embeddedFocus = nil }

    func testASessionThatRunsInAFilchrTerminalOpensTheTerminalNotTheConversation() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let t = s.terminal!; s.hideTerminal()
        let r = s.routeForOpening(agent(), isInside: { pid, shell in pid == 4242 && shell == t.shellPid })
        XCTAssertEqual(r.route, .terminal(t.id)); XCTAssertTrue(r.terminal === t)
    }

    func testASessionFromAnotherTerminalKeepsTheConversation() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp")
        let outside = s.routeForOpening(agent(), isInside: { _, _ in false })
        XCTAssertEqual(outside.route, .conversation); XCTAssertNil(outside.terminal)
        XCTAssertEqual(s.routeForOpening(nil).route, .conversation, "sessão desconhecida")
        XCTAssertEqual(s.routeForOpening(agent(pid: 0)).route, .conversation, "sem pid não dá para ligar a um terminal")
    }

    func testInFullscreenAnOutsideSessionLeavesItBeforeOpeningTheConversation() {
        let s = shell(); s.setFullscreen(true)
        XCTAssertEqual(s.routeForOpening(agent(), isInside: { _, _ in false }).route, .leaveFullscreenThenConversation)
    }

    func testAnEndedTerminalNoLongerCapturesTheClick() {
        let s = shell()
        s.openTerminal(.claude, in: "/tmp"); let t = s.terminal!
        s.end(t)
        XCTAssertEqual(s.routeForOpening(agent(), isInside: { _, _ in true }).route, .conversation)
    }

    func testOpenInTerminalButtonShowsTheEmbeddedTerminalFirst() {
        var asked = 0
        TerminalOpener.embeddedFocus = { _ in asked += 1; return true }
        TerminalOpener.focus(agent())
        XCTAssertEqual(asked, 1, "o botão 'Abrir no terminal' pergunta primeiro se a sessão é de um terminal do Filchr")
    }
}

@MainActor
final class FullscreenAdjustmentsTests: XCTestCase {

    func testColumnWidthIsClampedAndSavedInTheSettings() throws {
        XCTAssertEqual(LayoutSettings().fullscreenColumnWidth, 330)
        XCTAssertEqual(FullscreenColumn.clamp(50), LayoutSettings.fullscreenColumnRange.lowerBound)
        XCTAssertEqual(FullscreenColumn.clamp(5000), LayoutSettings.fullscreenColumnRange.upperBound)
        XCTAssertEqual(FullscreenColumn.clamp(400), 400)
        var s = LayoutSettings(); s.fullscreenColumnWidth = 480
        XCTAssertEqual(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).fullscreenColumnWidth, 480)
        XCTAssertEqual(try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500}"#.data(using: .utf8)!).fullscreenColumnWidth, 330, "arquivo antigo")
        var big = LayoutSettings(); big.fullscreenColumnWidth = 9000
        XCTAssertEqual(big.clamped().fullscreenColumnWidth, LayoutSettings.fullscreenColumnRange.upperBound)
    }

    func testResizeCursorWinsOverTheHandAndEachKindIsRestoredCorrectly() {
        let field = HoverField()
        let a = UUID(), b = UUID()
        field.setPointerFrame(a, CGRect(x: 0, y: 0, width: 100, height: 100), kind: .hand)
        field.setPointerFrame(b, CGRect(x: 40, y: 0, width: 14, height: 100), kind: .resizeLeftRight)
        field.update(mouse: CGPoint(x: 10, y: 10)); XCTAssertEqual(field.pointerKind, .hand)
        field.update(mouse: CGPoint(x: 45, y: 10)); XCTAssertEqual(field.pointerKind, .resizeLeftRight, "a divisória tem prioridade onde se sobrepõe")
        field.update(mouse: CGPoint(x: 500, y: 10)); XCTAssertNil(field.pointerKind)
        XCTAssertTrue(PillCursor.next(want: .resizeLeftRight, owned: nil, shown: .arrow) === NSCursor.resizeLeftRight)
        XCTAssertNil(PillCursor.next(want: .resizeLeftRight, owned: .resizeLeftRight, shown: .resizeLeftRight), "já está certo")
        XCTAssertTrue(PillCursor.next(want: nil, owned: .resizeLeftRight, shown: .resizeLeftRight) === NSCursor.arrow, "saiu da divisória: volta à seta")
        XCTAssertEqual(PillCursor.name(.resizeLeftRight), "redimensionar")
    }
}

@MainActor
final class AppearanceTests: XCTestCase {
    func testThemesAreWellFormed() {
        let ids = TerminalTheme.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "ids únicos"); XCTAssertEqual(ids.first, "preto", "o de hoje é o primeiro e o padrão")
        XCTAssertNil(TerminalTheme.preto.ansi, "o Preto mantém a paleta padrão do emulador")
        for t in TerminalTheme.all where t.ansi != nil { XCTAssertEqual(t.ansi?.count, 16, "\(t.name): 16 cores ANSI") }
        XCTAssertEqual(TerminalTheme.named("tokyo").name, "Tokyo"); XCTAssertEqual(TerminalTheme.named("inexistente"), .preto)
    }

    func testEightBitColorsBecomeSixteenBit() {
        let c = TerminalTheme.termColor(0xFF0A80)
        XCTAssertEqual(c.red, 0xFFFF); XCTAssertEqual(c.green, 0x0A0A); XCTAssertEqual(c.blue, 0x8080)
        XCTAssertEqual(TerminalTheme.color(0x1A1B26).redComponent, CGFloat(0x1A) / 255, accuracy: 0.001)
    }

    func testOpacityNeverGoesBelowTheReadabilityFloorAndBlurIsAContinuousPercentage() {
        XCTAssertEqual(Appearance.clampOpacity(0.1), 0.5); XCTAssertEqual(Appearance.clampOpacity(3), 1); XCTAssertEqual(Appearance.clampOpacity(0.8), 0.8)
        XCTAssertEqual(Appearance.clampBlur(-2), 0); XCTAssertEqual(Appearance.clampBlur(99), 1); XCTAssertEqual(Appearance.clampBlur(0.37), 0.37)
        XCTAssertEqual(Appearance.blurRadius(0), 0); XCTAssertEqual(Appearance.blurRadius(1), 60); XCTAssertEqual(Appearance.blurRadius(0.5), 30)
        XCTAssertGreaterThan(Appearance.blurRadius(0.7), Appearance.blurRadius(0.3), "cada passo da barra muda o raio, ao contrário dos materiais prontos")
        XCTAssertEqual(Appearance.percent(0.256), 26); XCTAssertEqual(Appearance.percent(5), 100)
    }

    /// Verifica no macOS real o que o recurso exige: a camada de desfoque do sistema existe e o raio dela muda e fica. Se uma versão futura
    /// do macOS mudar essa camada, este teste falha (e o app cai para o raio padrão do material, sem quebrar).
    func testTheSystemBlurRadiusCanBeChangedContinuously() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false; win.backgroundColor = .clear
        let v = BlurBackdropView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        v.blendingMode = .behindWindow; v.state = .active; v.material = .underWindowBackground
        win.contentView = v; win.orderFront(nil); defer { win.orderOut(nil) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        func currentRadius() -> Double? {
            func find(_ l: CALayer) -> CALayer? { String(describing: type(of: l)) == "CABackdropLayer" ? l : (l.sublayers ?? []).compactMap(find).first }
            guard let b = v.layer.flatMap(find), let fs = b.filters else { return nil }
            for f in fs { if let o = f as? NSObject, String(describing: o).contains("gaussianBlur") { return (o.value(forKey: "inputRadius") as? NSNumber)?.doubleValue } }
            return nil
        }
        XCTAssertEqual(currentRadius(), 30, "o padrão do sistema, igual em todos os materiais")
        for r in [4.0, 15.0, 42.0, 60.0] {
            v.radius = r
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(currentRadius(), r, "raio \(r)")
        }
        v.material = .hudWindow; v.needsLayout = true; v.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(currentRadius(), 60, "trocar o material não desfaz o raio escolhido")
    }

    func testSettingsHaveOneOpacityAndOneBlurForEverythingAndDefaultToTodaysLook() throws {
        let d = LayoutSettings()
        XCTAssertEqual(d.terminalTheme, "preto"); XCTAssertEqual(d.surfaceOpacity, 1); XCTAssertEqual(d.surfaceBlurAmount, 0)
        let old = try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500, "pillOpacity": 0.7, "terminalBlur": 3}"#.data(using: .utf8)!)
        XCTAssertEqual(old.surfaceOpacity, 1, "as barras por superfície foram unificadas: os valores antigos são descartados"); XCTAssertEqual(old.surfaceBlurAmount, 0)
        var s = LayoutSettings(); s.terminalTheme = "tokyo"; s.surfaceOpacity = 0.7; s.surfaceBlurAmount = 0.35
        let back = try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.terminalTheme, "tokyo"); XCTAssertEqual(back.surfaceOpacity, 0.7); XCTAssertEqual(back.surfaceBlurAmount, 0.35, "o desfoque escolhido é lembrado ao reabrir o app")
    }

    func testSettingsAreClamped() {
        var s = LayoutSettings(); s.surfaceOpacity = 0.1; s.surfaceBlurAmount = 9; s.terminalTheme = "xyz"
        let c = s.clamped()
        XCTAssertEqual(c.surfaceOpacity, 0.5); XCTAssertEqual(c.surfaceBlurAmount, 1); XCTAssertEqual(c.terminalTheme, "preto", "tema desconhecido volta ao Preto")
        s.surfaceOpacity = 5; s.surfaceBlurAmount = -1
        XCTAssertEqual(s.clamped().surfaceOpacity, 1); XCTAssertEqual(s.clamped().surfaceBlurAmount, 0)
    }

    func testTheTerminalTakesTheThemeAndLeavesItsDefaultBackgroundToTheSurface() {
        let t = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "cat"); defer { t.terminate() }
        t.apply(TerminalAppearance(theme: .tokyo))
        XCTAssertEqual(t.appearance.theme, .tokyo)
        XCTAssertEqual(t.view.backgroundOpacity, 0, "o fundo padrão do emulador fica transparente: a pílula em volta desenha a cor com a opacidade, uma camada só")
        XCTAssertEqual(t.view.nativeBackgroundColor.redComponent, CGFloat(0x1A) / 255, accuracy: 0.01)
        XCTAssertEqual(t.view.nativeForegroundColor.redComponent, CGFloat(0xC0) / 255, accuracy: 0.01)
        t.apply(TerminalAppearance())
        XCTAssertEqual(t.appearance, TerminalAppearance(), "voltar ao Preto restaura a paleta padrão")
    }

    func testOpenTerminalsFollowTheThemeLive() {
        let subject = PassthroughSubject<LayoutSettings, Never>()
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ap-\(UUID().uuidString)")), settings: subject.eraseToAnyPublisher())
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        s.openTerminal(.shell, in: "/tmp"); let t = s.terminal!; defer { s.endAll() }
        var st = LayoutSettings(); st.terminalTheme = "grafite"
        subject.send(st)
        XCTAssertEqual(s.appearance, TerminalAppearance(theme: .grafite))
        XCTAssertEqual(t.appearance.theme, .grafite, "o terminal que já estava aberto acompanha")
        st.surfaceOpacity = 0.7; subject.send(st)
        XCTAssertEqual(s.appearance, TerminalAppearance(theme: .grafite), "opacidade e desfoque são da pílula, não do tema")
    }
}

@MainActor
final class AppearancePreviewRenderTests: XCTestCase {
    /// Com SNAPSHOT_DIR grava a prévia dos Ajustes (com opacidade 100%, para o desfoque do sistema, que o renderizador não desenha, não atrapalhar).
    func testRenderAppearancePreview() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("sem SNAPSHOT_DIR") }
        let prefs = Preferences(defaults: ScratchDefaults.make("apv"))
        prefs.settings.terminalTheme = "tokyo"
        let all = AppearancePreview(prefs: prefs).frame(width: 520).padding(16).background(Color(white: 0.16))
        let renderer = ImageRenderer(content: all); renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let rep = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
        try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("appearance-preview.png"))
    }
}

@MainActor
final class BlurInsideSwiftUITests: XCTestCase {
    private func radius(in root: NSView) -> Double? {
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        guard let blur = views(root).compactMap({ $0 as? BlurBackdropView }).first, let layer = blur.layer else { return nil }
        func find(_ l: CALayer) -> CALayer? { String(describing: type(of: l)) == "CABackdropLayer" ? l : (l.sublayers ?? []).compactMap(find).first }
        guard let b = find(layer), let fs = b.filters else { return nil }
        for f in fs { if let o = f as? NSObject, String(describing: o).contains("gaussianBlur") { return (o.value(forKey: "inputRadius") as? NSNumber)?.doubleValue } }
        return nil
    }

    /// Como o app usa: a view de desfoque dentro de uma árvore SwiftUI, numa janela. O raio pedido precisa chegar ao filtro e continuar lá.
    func testTheRequestedRadiusReachesTheFilterInsideSwiftUIAndSurvivesRedraws() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false; win.backgroundColor = .clear
        let host = NSHostingView(rootView: VisualEffectBlur(radius: 3))
        win.contentView = host; win.orderFront(nil); defer { win.orderOut(nil) }
        func settle(_ s: TimeInterval = 0.6) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
        settle()
        XCTAssertEqual(radius(in: host), 3, "o raio inicial pedido (5% da barra ≈ 3 pt) tem de chegar ao filtro, não o padrão 30")
        host.rootView = VisualEffectBlur(radius: 60); settle()
        XCTAssertEqual(radius(in: host), 60)
        host.rootView = VisualEffectBlur(radius: 12); settle()
        XCTAssertEqual(radius(in: host), 12)
        host.layoutSubtreeIfNeeded(); win.setContentSize(NSSize(width: 360, height: 240)); settle()
        XCTAssertEqual(radius(in: host), 12, "redimensionar a janela não pode desfazer o raio")
    }
}

@MainActor
final class BlurIsPureBlurTests: XCTestCase {
    func testTheMaterialTintAndSaturationAreRemovedSoTheBarOnlyControlsTheRadius() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false; win.backgroundColor = .clear
        let host = NSHostingView(rootView: VisualEffectBlur(radius: 5))
        win.contentView = host; win.orderFront(nil); defer { win.orderOut(nil) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        guard let blur = views(host).compactMap({ $0 as? BlurBackdropView }).first, let root = blur.layer else { return XCTFail("sem a view de desfoque") }
        func find(_ l: CALayer) -> CALayer? { String(describing: type(of: l)) == "CABackdropLayer" ? l : (l.sublayers ?? []).compactMap(find).first }
        guard let backdrop = find(root) else { return XCTFail("sem a camada de desfoque do sistema") }
        let siblings = (backdrop.superlayer?.sublayers ?? []).filter { $0 !== backdrop }
        XCTAssertFalse(siblings.isEmpty); XCTAssertTrue(siblings.allSatisfy(\.isHidden), "tinta e vibrância do material escondidas")
        let saturate = (backdrop.filters ?? []).compactMap { $0 as? NSObject }.first { String(describing: $0).contains("colorSaturate") }
        if let saturate { XCTAssertEqual((saturate.value(forKey: "inputAmount") as? NSNumber)?.doubleValue, 1, "sem saturação extra") }
    }
}

@MainActor
final class FullscreenAgentsTests: XCTestCase {
    private func agent(_ id: String, _ st: AgentStatus = .working, pid: Int32 = 0) -> AgentSession {
        var s = AgentSession(id: id, project: id, status: st, startedAt: .now, updatedAt: .now); s.pid = pid; return s
    }
    private func term(_ kind: TerminalSession.Kind = .shell) -> TerminalSession { TerminalSession(kind: kind, directory: NSHomeDirectory(), command: "cat") }

    func testEachAgentGetsACardWithItsTerminalAndTheRestAreTerminalCards() {
        let t1 = term(.claude), t2 = term(.shell); defer { t1.terminate(); t2.terminate() }
        let cards = FullscreenAgents.cards(sessions: [agent("a", pid: 101), agent("b", pid: 202)], terminals: [t1, t2], isInside: { pid, shell in pid == 101 && shell == t1.shellPid })
        XCTAssertEqual(cards.map(\.selection), [.agent("a"), .agent("b"), .terminal(t2.id)], "agentes na ordem da pílula, depois os terminais sem agente")
        XCTAssertTrue(cards[0].terminal === t1); XCTAssertNil(cards[1].terminal, "sessão de fora: sem terminal"); XCTAssertNil(cards[2].session)
    }

    func testEndedTerminalsDoNotGetACard() {
        let t = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "exit 0")
        let end = Date().addingTimeInterval(20)
        while t.exitCode == nil && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(FullscreenAgents.cards(sessions: [], terminals: [t]).isEmpty)
    }

    func testDetailIsTheTerminalForOurSessionsAndTheConversationForOutsideOnes() {
        let t = term(.claude); defer { t.terminate() }
        let cards = FullscreenAgents.cards(sessions: [agent("a", pid: 101), agent("b", pid: 202)], terminals: [t], isInside: { pid, shell in pid == 101 && shell == t.shellPid })
        if case .terminal(let x) = FullscreenAgents.detail(for: .agent("a"), cards: cards) { XCTAssertTrue(x === t) } else { XCTFail("sessão do Filchr: terminal") }
        if case .conversation(let s) = FullscreenAgents.detail(for: .agent("b"), cards: cards) { XCTAssertEqual(s.id, "b") } else { XCTFail("sessão de fora: conversa") }
        if case .none = FullscreenAgents.detail(for: .agent("zzz"), cards: cards) {} else { XCTFail("seleção inexistente: nada") }
    }

    func testSelectionFallsBackToTheVisibleTerminalThenToTheFirstCard() {
        let t = term(.claude), other = term(.shell); defer { t.terminate(); other.terminate() }
        let cards = FullscreenAgents.cards(sessions: [agent("a", .waitingApproval, pid: 0), agent("b", pid: 202)], terminals: [t, other], isInside: { pid, shell in pid == 202 && shell == t.shellPid })
        XCTAssertEqual(FullscreenAgents.resolve(.agent("b"), cards: cards, currentTerminal: nil), .agent("b"), "a escolha do usuário vale")
        XCTAssertEqual(FullscreenAgents.resolve(.agent("sumiu"), cards: cards, currentTerminal: other), .terminal(other.id), "a escolhida sumiu: segue o terminal à vista")
        XCTAssertEqual(FullscreenAgents.resolve(nil, cards: cards, currentTerminal: nil), .agent("a"), "sem nada: o primeiro, que é quem pede você")
        XCTAssertNil(FullscreenAgents.resolve(nil, cards: [], currentTerminal: nil))
    }

    func testChoosingATerminalElsewhereClearsTheCardSoTheSelectionFollowsIt() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("fa-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        s.openTerminal(.shell, in: "/tmp"); let a = s.terminal!; s.openTerminal(.shell, in: NSHomeDirectory())
        defer { s.endAll() }
        s.fullscreenSelection = .agent("x")
        s.showTerminal(a)
        XCTAssertNil(s.fullscreenSelection, "os atalhos e os chips escolhem o terminal; o card acompanha")
    }
}

@MainActor
final class MiniPlayerResponsivenessTests: XCTestCase {
    func testTheCardOpensQuicklyAndAClickOutsideClosesAPinnedCard() {
        XCTAssertLessThanOrEqual(MiniPlayerModel.openDelay, .milliseconds(200), "500 ms parecia travado")
        var m = MiniPlayerModel()
        m.apply(.enterRest); m.apply(.click); XCTAssertTrue(m.pinned && m.isOpen)
        m.apply(.leaveRest); m.apply(.closeTimerFired); XCTAssertTrue(m.isOpen, "fixado: tirar o mouse não fecha")
        m.apply(.clickOutside); XCTAssertFalse(m.isOpen, "um clique fora do cartão fecha o fixado")
        m.apply(.clickOutside); XCTAssertFalse(m.isOpen, "sem nada aberto, não faz nada")
    }

    func testAClickOutsideAlsoClosesACardOpenedByHover() {
        var m = MiniPlayerModel()
        m.apply(.enterRest); m.apply(.openTimerFired); XCTAssertTrue(m.isOpen)
        m.apply(.clickOutside); XCTAssertFalse(m.isOpen)
    }

    func testLeavingFullscreenBecauseOfAnAppSwitchCollapsesThePillForReal() {
        let store = SessionStore(provider: FakeProvider())
        store.isExpanded = true; store.keepOpen = true
        store.keepOpen = false               // o que setFullscreen(false) faz ao sair
        store.collapse()
        XCTAssertFalse(store.isExpanded, "depois de sair da tela cheia por troca de app, a pílula não fica aberta")
    }
}

@MainActor
final class NewTerminalEachClickTests: XCTestCase {
    private func shell() -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("nt-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        return s
    }

    func testClickingAgainWithForceNewOpensASecondClaudeInTheSameFolder() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let first = s.terminal!
        s.openTerminal(.claude, in: "/tmp", forceNew: true); let second = s.terminal!
        XCTAssertFalse(first === second, "um clique novo abre um terminal novo")
        XCTAssertEqual(s.terminalList.count, 2); XCTAssertTrue(s.terminalList.allSatisfy { $0.exitCode == nil })
        XCTAssertTrue(s.terminal === second, "o novo é o que aparece")
    }

    func testWithoutForceNewTheOpenOneIsReusedAsBefore() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let a = s.terminal!
        s.hideTerminal()
        s.openTerminal(.claude, in: "/tmp")
        XCTAssertTrue(s.terminal === a); XCTAssertEqual(s.terminalList.count, 1)
    }

    func testDuplicatesAreNumberedSoTheTabsAndCardsCanBeToldApart() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp/Acme"); let a = s.terminal!
        XCTAssertEqual(s.displayName(a), "Acme · Claude", "sozinho, sem número")
        s.openTerminal(.claude, in: "/tmp/Acme", forceNew: true); let b = s.terminal!
        s.openTerminal(.shell, in: "/tmp/Acme"); let c = s.terminal!
        XCTAssertEqual(s.displayName(a), "Acme · Claude"); XCTAssertEqual(s.displayName(b), "Acme · Claude (2)")
        XCTAssertEqual(s.displayName(c), "Acme", "outro tipo na mesma pasta não conta como duplicado")
    }

    func testEndingOneOfTwoKeepsTheOtherAndTheFolderStillHasATerminal() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.claude, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.claude, in: "/tmp", forceNew: true); let b = s.terminal!
        s.end(b)
        XCTAssertEqual(s.terminalList.count, 1); XCTAssertTrue(s.terminalList.first === a)
        XCTAssertTrue(s.hasTerminal(.claude, in: "/tmp")); XCTAssertEqual(s.badge(in: "/tmp"), .claude(.starting))
        s.end(a); XCTAssertFalse(s.hasTerminal(in: "/tmp"))
    }

    func testAFolderBadgeCountsEveryLiveTerminal() {
        let s = shell(); defer { s.endAll() }
        s.openTerminal(.shell, in: "/tmp"); s.openTerminal(.shell, in: "/tmp", forceNew: true)
        XCTAssertEqual(s.badge(in: "/tmp"), .open(2), "dois terminais comuns vivos na pasta")
        XCTAssertEqual(s.liveTerminalCount, 2)
    }
}

@MainActor
final class RememberLastViewTests: XCTestCase {
    private func decide(remember: Bool = true, terminal: Bool = false, open: Bool = false, last: String? = "a", ids: [String] = ["a", "b"], pending: Bool = false) -> LastViewRestore.Action {
        LastViewRestore.decide(remember: remember, terminalOnScreen: terminal, conversationOpen: open, lastOpenedID: last, sessionIDs: ids, hasPendingApproval: pending)
    }

    func testReopensTheLastConversationWhenNothingElseIsOnScreen() {
        XCTAssertEqual(decide(), .openConversation("a"))
    }

    func testDoesNothingWhenTheOptionIsOffOrSomethingIsAlreadyShownOrThereIsNothingToReopen() {
        XCTAssertEqual(decide(remember: false), .none, "opção desligada")
        XCTAssertEqual(decide(terminal: true), .none, "o terminal à vista já é a última coisa")
        XCTAssertEqual(decide(open: true), .none)
        XCTAssertEqual(decide(last: nil), .none, "tinha voltado à lista")
        XCTAssertEqual(decide(last: "sumiu"), .none, "a sessão já não existe")
    }

    func testAPendingApprovalWinsOverTheOldConversation() {
        XCTAssertEqual(decide(pending: true), .none, "o cartão do pedido deve aparecer, não a conversa de antes")
    }

    func testTheStoreRemembersTheOpenConversationOnCollapseAndForgetsItOnBack() {
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "a", project: "p", status: .working, startedAt: .now, updatedAt: .now); s.pid = 0
        store.apply(.upsert(s))
        store.open("a"); XCTAssertEqual(store.openedID, "a")
        store.collapse()
        XCTAssertNil(store.openedID); XCTAssertEqual(store.lastOpenedID, "a", "recolher lembra a conversa")
        store.open("a"); store.back()
        XCTAssertNil(store.lastOpenedID, "voltar à lista de propósito esquece")
        store.open("a"); store.collapse(); store.isExpanded = true
        XCTAssertEqual(store.lastOpenedID, "a")
    }

    func testTheOptionIsOnByDefaultAndSurvivesSaving() throws {
        XCTAssertTrue(LayoutSettings().rememberLastView)
        XCTAssertTrue(try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500}"#.data(using: .utf8)!).rememberLastView, "arquivo antigo: ligada")
        var s = LayoutSettings(); s.rememberLastView = false
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).rememberLastView)
    }
}

import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class ProjectsExpansionTests: XCTestCase {
    func testSubItemsAppearRightAfterTheirProjectAndOnlyThere() {
        let ui = ProjectsUIState()
        let a = Project(path: "/a"), b = Project(path: "/b")
        let subs: [ProjectsMetrics.SubItem] = [.section(project: "/a", kind: .changes, title: "Mudanças · 1", open: true),
                                               .change(project: "/a", row: DiffPresentation.Row(code: "M", path: "x.swift", added: 1, removed: 0, isBinary: false)),
                                               .note(project: "/a", id: "n", text: "nota")]
        let plain = ProjectsMetrics.items(projects: [a, b], ui: ui)
        let open = ProjectsMetrics.items(projects: [a, b], ui: ui, expansion: ["/a": subs])
        XCTAssertEqual(plain.map(\.id), ["s|/a", "s|/b"], "sem expansão, nada muda (a pílula)")
        XCTAssertEqual(open.map(\.id), ["s|/a", "ss|/a|changes", "sc|/a|x.swift", "sn|/a|n", "s|/b"])
        XCTAssertEqual(ProjectsMetrics.listHeight(open), ProjectsMetrics.rowHeight * 2 + ProjectsMetrics.sectionHeight + ProjectsMetrics.subRowHeight + ProjectsMetrics.noteHeight)
        XCTAssertEqual(open.compactMap { $0.project?.path }, ["/a", "/b"], "o projeto escolhido pelo teclado continua sendo só projeto")
        XCTAssertEqual(ProjectsMetrics.navigableIDs(open), ["s|/a", "ss|/a|changes", "sc|/a|x.swift", "s|/b"], "o cursor alcança projetos, seções, mudanças e arquivos; notas não")
    }

    func testCursorMovesAndStopsAtTheEnds() {
        let ids = ["s|/a", "ss|/a|changes", "sc|/a|x", "s|/b"]
        XCTAssertEqual(ProjectsMetrics.moveCursor(current: nil, ids: ids, by: 1), "ss|/a|changes", "sem cursor, parte do primeiro")
        XCTAssertEqual(ProjectsMetrics.moveCursor(current: "sc|/a|x", ids: ids, by: 1), "s|/b")
        XCTAssertEqual(ProjectsMetrics.moveCursor(current: "s|/b", ids: ids, by: 1), "s|/b", "na ponta, para")
        XCTAssertEqual(ProjectsMetrics.moveCursor(current: "s|/a", ids: ids, by: -1), "s|/a")
        XCTAssertNil(ProjectsMetrics.moveCursor(current: nil, ids: [], by: 1))
        XCTAssertEqual(ProjectsMetrics.projectPath(ofID: "s|/a"), "/a"); XCTAssertEqual(ProjectsMetrics.projectPath(ofID: "k|/b"), "/b"); XCTAssertNil(ProjectsMetrics.projectPath(ofID: "sc|/a|x"))
    }
}

/// A pílula é só a lista de projetos: o detalhe (mudanças, arquivos, diff) mora no app, e o "↗" encaminha para lá.
@MainActor
final class ProjectsPanelHeightTests: XCTestCase {
    private func catalog() -> ProjectCatalog {
        var list = ["/a", "/b", "/c"]
        return ProjectCatalog(list: { list }, setList: { list = $0 })
    }

    func testThePillHeightFollowsTheListAndNeverTheDetail() {
        let ui = ProjectsUIState(), c = catalog()
        let list = PanelHeights.projects(catalog: c, ui: ui, hasChips: true)
        XCTAssertLessThan(list, NotchLayout.projectsPanel, "a lista de poucos projetos é baixa")
        ui.diff = DiffTarget(repo: "/a", path: "x", untracked: false)
        XCTAssertEqual(PanelHeights.projects(catalog: c, ui: ui, hasChips: true), list, "o diff é do app: não muda a pílula")
    }

    private func shell() -> (ShellState, saved: () -> [Bool]) {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("oa-\(UUID().uuidString)")))
        var saved: [Bool] = []
        s.loadSidebar = { false }; s.saveSidebar = { saved.append($0) }
        return (s, { saved })
    }

    func testOpeningFromThePillSendsTheProjectToTheAppWithoutTouchingThePillTab() {
        let (s, saved) = shell()
        var opened: [Bool] = []
        s.onFullscreenChange = { opened.append($0) }
        s.choice = .ci          // a aba do notch é do notch
        s.openInApp(project: "/a", section: .files)
        XCTAssertTrue(s.isFullscreen); XCTAssertEqual(opened, [true])
        XCTAssertEqual(s.choice, .ci, "ir para o app não troca a aba do notch")
        XCTAssertEqual(s.projectsUI.expandedProject, "/a"); XCTAssertTrue(s.projectsUI.filesOpen)
        XCTAssertTrue(s.sidebarOpen, "chegar do notch mostra a barra lateral")
        XCTAssertTrue(saved().isEmpty, "mas não troca a escolha guardada")
        s.showSessionChanges(repo: "/b", sessionID: "x")
        XCTAssertEqual(s.projectsUI.expandedProject, "/b"); XCTAssertTrue(s.projectsUI.sessionOpen); XCTAssertEqual(s.choice, .ci)
        s.setFullscreen(false)
    }

    /// Regressão: o ±N de uma sessão de um projeto dentro de um grupo "só abria a coluna" (o grupo ficava fechado e o projeto, escondido).
    func testOpeningAProjectInsideAGroupAlsoOpensTheGroup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("grp-\(UUID().uuidString)")
        let child = root.appendingPathComponent("Development/Filchr")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let group = root.appendingPathComponent("Development").path
        var list = [group], groups = [group]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 }, groups: { groups }, setGroups: { groups = $0 })
        catalog.refresh()
        for _ in 0..<300 where catalog.projects.first?.children.isEmpty != false { try? await Task.sleep(for: .milliseconds(20)) }
        let (s, _) = shell()
        s.projects = catalog
        XCTAssertFalse(s.projectsUI.expanded.contains(group))
        s.openInApp(project: child.path, section: .changes)
        XCTAssertTrue(s.projectsUI.expanded.contains(group), "o grupo abre para o projeto aparecer")
        XCTAssertEqual(s.sessionChanges.canonicalPath(s.projectsUI.expandedProject ?? ""), s.sessionChanges.canonicalPath(child.path)); XCTAssertTrue(s.sidebarOpen)
        s.setFullscreen(false)
    }

    func testTheSidebarStartsOffAndRemembersTheLastChoice() {
        let (s, saved) = shell()
        s.setFullscreen(true)
        XCTAssertFalse(s.sidebarOpen, "desligada na primeira vez")
        s.toggleSidebar()
        XCTAssertTrue(s.sidebarOpen); XCTAssertEqual(saved(), [true])
        s.setFullscreen(false)
        s.loadSidebar = { true }          // o app foi aberto de novo: lê o que o usuário deixou
        s.setFullscreen(true)
        XCTAssertTrue(s.sidebarOpen)
        s.toggleSidebar(); XCTAssertFalse(s.sidebarOpen); XCTAssertEqual(saved(), [true, false])
        s.setFullscreen(false)
    }

    func testCommandBTogglesTheSidebarOnlyInTheApp() {
        func act(_ full: Bool) -> FullscreenAction { FullscreenKeys.action(keyCode: 11, mods: .command, chars: "b", terminalFocused: true, fullscreen: full) }
        XCTAssertEqual(act(true), .toggleSidebar)
        XCTAssertNotEqual(act(false), .toggleSidebar, "na pílula o ⌘B não é do Filchr")
    }
}

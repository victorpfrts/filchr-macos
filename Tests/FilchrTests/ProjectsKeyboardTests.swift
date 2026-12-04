import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class ProjectsKeyboardTests: XCTestCase {
    private let a = Project(path: "/a"), b = Project(path: "/b")
    private let change = DiffPresentation.Row(code: "M", path: "x.swift", added: 1, removed: 0, isBinary: false)
    private func tree(_ name: String, folder: Bool, open: Bool = false) -> FileTreeRow {
        FileTreeRow(path: name, name: name, depth: 0, isFolder: folder, isOpen: open, hasChanges: false)
    }

    /// Dois projetos; o /a aberto com a seção Mudanças (aberta, 1 linha) e a seção Arquivos (aberta, uma pasta fechada e um arquivo).
    private func items(changesOpen: Bool = true, filesOpen: Bool = true) -> [ProjectsMetrics.Item] {
        let subs: [ProjectsMetrics.SubItem] = [
            .section(project: "/a", kind: .changes, title: "Mudanças · 1", open: changesOpen),
            .change(project: "/a", row: change),
            .section(project: "/a", kind: .files, title: "Arquivos", open: filesOpen),
            .file(project: "/a", row: tree("docs", folder: true)),
            .file(project: "/a", row: tree("README.md", folder: false)),
            .note(project: "/a", id: "n", text: "nota"),
        ]
        return ProjectsMetrics.items(projects: [a, b], ui: ProjectsUIState(), expansion: ["/a": subs])
    }

    private func cmd(_ key: ProjectsListKey, on cursor: String?, expanded: String? = "/a", expandable: Bool = true, _ its: [ProjectsMetrics.Item]? = nil) -> ProjectsKeyboard.Command {
        ProjectsKeyboard.command(key, items: its ?? items(), cursor: cursor, expandedProject: expanded, expandable: expandable)
    }

    func testUpAndDownWalkProjectsSectionsChangesAndFilesButNotNotes() {
        XCTAssertEqual(cmd(.down, on: "s|/a"), .move(to: "ss|/a|changes"))
        XCTAssertEqual(cmd(.down, on: "ss|/a|changes"), .move(to: "sc|/a|x.swift"))
        XCTAssertEqual(cmd(.down, on: "sf|/a|d|docs"), .move(to: "sf|/a|f|README.md"))
        XCTAssertEqual(cmd(.down, on: "sf|/a|f|README.md"), .move(to: "s|/b"), "a nota é pulada")
        XCTAssertEqual(cmd(.up, on: "s|/b"), .move(to: "sf|/a|f|README.md"))
        XCTAssertEqual(cmd(.down, on: "s|/b"), .move(to: "s|/b"), "na ponta, para")
        XCTAssertEqual(cmd(.down, on: nil), .move(to: "ss|/a|changes"), "sem cursor, parte do primeiro")
    }

    func testEnterOpensWhatIsUnderTheCursorAndLaunchesClaudeOnProjects() {
        XCTAssertEqual(cmd(.enter, on: "ss|/a|changes"), .toggleSection(project: "/a", kind: .changes))
        XCTAssertEqual(cmd(.enter, on: "sc|/a|x.swift"), .openChange(project: "/a", row: change))
        XCTAssertEqual(cmd(.enter, on: "sf|/a|d|docs"), .toggleFolder(project: "/a", path: "docs"))
        XCTAssertEqual(cmd(.enter, on: "sf|/a|f|README.md"), .openFile(project: "/a", path: "README.md"))
        XCTAssertEqual(cmd(.enter, on: "s|/a"), .launchClaude, "sobre um projeto, o de sempre")
        XCTAssertEqual(cmd(.enter, on: nil), .launchClaude)
        XCTAssertEqual(cmd(.enter, on: "id-que-sumiu"), .launchClaude)
    }

    func testRightOpensAndLeftClosesProjectsSectionsAndFolders() {
        // projeto
        XCTAssertEqual(cmd(.right, on: "s|/b"), .toggleProject(path: "/b"), "→ abre o fechado")
        XCTAssertEqual(cmd(.right, on: "s|/a"), .none, "→ no já aberto não faz nada")
        XCTAssertEqual(cmd(.left, on: "s|/a"), .toggleProject(path: "/a"), "← fecha o aberto")
        XCTAssertEqual(cmd(.left, on: "s|/b"), .none, "← no fechado não faz nada")
        // seção
        XCTAssertEqual(cmd(.left, on: "ss|/a|changes"), .toggleSection(project: "/a", kind: .changes))
        XCTAssertEqual(cmd(.right, on: "ss|/a|changes"), .none)
        XCTAssertEqual(cmd(.right, on: "ss|/a|changes", items(changesOpen: false)), .toggleSection(project: "/a", kind: .changes))
        // pasta e arquivo
        XCTAssertEqual(cmd(.right, on: "sf|/a|d|docs"), .toggleFolder(project: "/a", path: "docs"))
        XCTAssertEqual(cmd(.left, on: "sf|/a|d|docs"), .none, "pasta já fechada")
        XCTAssertEqual(cmd(.right, on: "sf|/a|f|README.md"), .openFile(project: "/a", path: "README.md"), "→ num arquivo abre")
        XCTAssertEqual(cmd(.left, on: "sf|/a|f|README.md"), .none)
        // mudança
        XCTAssertEqual(cmd(.right, on: "sc|/a|x.swift"), .openChange(project: "/a", row: change))
        XCTAssertEqual(cmd(.left, on: "sc|/a|x.swift"), .none)
    }

    func testLeftAndRightDoNothingWhereProjectsCannotExpand() {
        XCTAssertEqual(cmd(.right, on: "s|/b", expandable: false), .none, "na pílula não se abre projeto na lista")
        XCTAssertEqual(cmd(.left, on: "s|/a", expandable: false), .none)
        XCTAssertEqual(cmd(.right, on: nil), .none)
    }

    func testSessionChangesOpenLikeChangesButAgainstTheSessionSnapshot() {
        let row = DiffPresentation.Row(code: "M", path: "s.swift", added: 2, removed: 1, isBinary: false)
        let subs: [ProjectsMetrics.SubItem] = [.section(project: "/a", kind: .session, title: "Sessão · 1", open: true), .sessionChange(project: "/a", row: row), .note(project: "/a", id: "since", text: "Desde 14:02")]
        let its = ProjectsMetrics.items(projects: [a, b], ui: ProjectsUIState(), expansion: ["/a": subs])
        XCTAssertEqual(its.map(\.id), ["s|/a", "ss|/a|session", "sx|/a|s.swift", "sn|/a|since", "s|/b"])
        XCTAssertEqual(ProjectsMetrics.navigableIDs(its), ["s|/a", "ss|/a|session", "sx|/a|s.swift", "s|/b"], "a mudança da sessão é navegável; a legenda não")
        XCTAssertEqual(cmd(.enter, on: "sx|/a|s.swift", its), .openSessionChange(project: "/a", row: row))
        XCTAssertEqual(cmd(.right, on: "sx|/a|s.swift", its), .openSessionChange(project: "/a", row: row))
        XCTAssertEqual(cmd(.left, on: "sx|/a|s.swift", its), .none)
        XCTAssertEqual(cmd(.enter, on: "ss|/a|session", its), .toggleSection(project: "/a", kind: .session))
        XCTAssertEqual(cmd(.left, on: "ss|/a|session", its), .toggleSection(project: "/a", kind: .session), "← fecha a seção aberta")
        XCTAssertEqual(ProjectsMetrics.listHeight(its), ProjectsMetrics.rowHeight * 2 + ProjectsMetrics.sectionHeight + ProjectsMetrics.subRowHeight + ProjectsMetrics.noteHeight)
    }

    func testEscapeBlursTheList() {
        XCTAssertEqual(cmd(.escape, on: "s|/a"), .blurList); XCTAssertEqual(cmd(.escape, on: nil), .blurList)
    }

    func testAMissingProjectCannotBeExpanded() {
        var gone = Project(path: "/gone"); gone.exists = false
        let its = ProjectsMetrics.items(projects: [gone], ui: ProjectsUIState())
        XCTAssertEqual(ProjectsKeyboard.command(.right, items: its, cursor: "s|/gone", expandedProject: nil, expandable: true), .none, "pasta que não existe mais")
    }
}

final class ListFocusKeysTests: XCTestCase {
    private func act(_ key: UInt16, _ mods: NSEvent.ModifierFlags = [], listFocused: Bool = true, term: Bool = false, field: Bool = false, full: Bool = true,
                     viewer: ViewerScope = .none) -> FullscreenAction {
        FullscreenKeys.action(keyCode: key, mods: mods, chars: nil, terminalFocused: term, fullscreen: full, fieldFocused: field, viewer: viewer, listFocused: listFocused)
    }

    func testArrowsReturnAndEscapeBelongToTheFocusedList() {
        XCTAssertEqual(act(126), .listKey(.up)); XCTAssertEqual(act(125), .listKey(.down))
        XCTAssertEqual(act(123), .listKey(.left)); XCTAssertEqual(act(124), .listKey(.right))
        XCTAssertEqual(act(36), .listKey(.enter)); XCTAssertEqual(act(76), .listKey(.enter), "⏎ do teclado numérico")
        XCTAssertEqual(act(53), .listKey(.escape), "Esc com a lista em foco só devolve o foco; não sai da tela cheia")
    }

    func testTheTerminalAndTextFieldsKeepTheirKeys() {
        for key: UInt16 in [126, 125, 123, 124, 36] {
            XCTAssertEqual(act(key, term: true), .none, "tecla \(key) no terminal é do programa")
            XCTAssertEqual(act(key, field: true), .none, "tecla \(key) num campo de texto é do campo")
        }
        XCTAssertEqual(act(53, term: true), .none, "Esc no terminal é do Claude")
    }

    func testWithoutListFocusNothingChanges() {
        XCTAssertEqual(act(125, listFocused: false), .none, "sem foco na lista, a seta não é do Filchr")
        XCTAssertEqual(act(53, listFocused: false), .none, "e o Esc não faz nada")
        XCTAssertEqual(act(53, listFocused: false, viewer: .diff), .closeViewer)
        XCTAssertEqual(act(125, listFocused: true, full: false), .none, "só na tela cheia")
    }

    func testCommandAndOptionCombinationsStayWithTheirOwnShortcuts() {
        XCTAssertEqual(act(125, .command), .none, "⌘↓ não é a seta da lista")
        XCTAssertEqual(act(36, .command), .none, "⌘⏎ continua sendo do campo de busca")
        XCTAssertEqual(act(48, .option), .cycleTab(1), "⌥Tab continua trocando de aba")
    }
}

@MainActor
final class ListFocusFlowTests: XCTestCase {
    private func shell() -> ShellState { ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("lf-\(UUID().uuidString)"))) }

    func testOpeningChangesFocusesTheListAndFocusingTheTerminalReleasesIt() {
        let s = shell()
        XCTAssertFalse(s.projectsUI.listFocused)
        s.showChanges(of: "/p")
        XCTAssertTrue(s.projectsUI.listFocused, "⌘⇧D e o selo ● N já deixam as setas navegando pelas mudanças")
        s.focusTerminal()
        XCTAssertFalse(s.projectsUI.listFocused)
    }

    func testRowStylesMatchWhatTheListCountsForItsHeight() {
        XCTAssertEqual(RowStyle.column.height, ProjectsMetrics.subRowHeight, "a lista soma essa altura por linha: a linha tem de ter exatamente ela")
        XCTAssertNil(RowStyle.pill.height, "na pílula a altura vem do conteúdo")
        XCTAssertGreaterThan(RowStyle.column.leading, RowStyle.pill.leading)
    }

    func testStatusColorsMatchTheGitCodes() {
        func color(_ c: String) -> Color { DiffPresentation.Row(code: c, path: "x", added: nil, removed: nil, isBinary: false).statusColor }
        XCTAssertEqual(color("A"), .ok); XCTAssertEqual(color("D"), .bad); XCTAssertEqual(color("U"), .bad)
        XCTAssertEqual(color("M"), .warn); XCTAssertEqual(color("?"), .white.opacity(0.5))
    }
}

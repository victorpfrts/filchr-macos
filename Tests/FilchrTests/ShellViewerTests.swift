import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class ShellViewerTests: XCTestCase {
    private func shell() -> ShellState { ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("sv-\(UUID().uuidString)"))) }
    private func settle(_ until: () -> Bool) async { for _ in 0..<200 where !until() { try? await Task.sleep(for: .milliseconds(10)) } }

    func testOpeningADiffKeepsTheUnsavedFileInItsTab() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "um\n".write(to: dir.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let s = shell()
        s.setFullscreen(true)
        s.openFile(root: dir.path, relative: "a.md")
        await settle { s.viewer.state == .loaded }
        XCTAssertEqual(s.viewerScope, .file)
        s.viewer.edit("alterado\n")

        let t = DiffTarget(repo: dir.path, path: "a.md", untracked: true)
        s.openDiff(t)
        XCTAssertEqual(s.projectsUI.diff, t); XCTAssertEqual(s.viewerScope, .diff)
        XCTAssertEqual(s.viewer.text, "alterado\n", "o diff não descarta o que está na aba")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.md")), "um\n", "nada é gravado")

        s.closeViewer()          // fecha o diff; a aba volta
        XCTAssertNil(s.projectsUI.diff); XCTAssertEqual(s.viewerScope, .file); XCTAssertTrue(s.viewer.isDirty)

        s.openFile(root: dir.path, relative: "a.md")
        XCTAssertNil(s.projectsUI.diff); XCTAssertEqual(s.tabs.tabs.count, 1, "o mesmo arquivo só ganha o foco")
        s.closeViewer()
        XCTAssertEqual(s.viewer.banner, .confirmLeave, "fechar a aba com alterações pergunta")
        s.viewer.resolveLeave(.discard)
        XCTAssertTrue(s.tabs.isEmpty); XCTAssertEqual(s.viewerScope, .none)
    }

    func testTabsPreviewIsReusedAndEditingOrDoubleClickPinsIt() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["a", "b", "c", "d"] { try "x\n".write(to: dir.appendingPathComponent("\(n).md"), atomically: true, encoding: .utf8) }
        let s = shell(); s.setFullscreen(true)
        s.openFile(root: dir.path, relative: "a.md")
        s.openFile(root: dir.path, relative: "b.md")
        XCTAssertEqual(s.tabs.tabs.count, 1, "o clique simples reaproveita a aba de prévia")
        XCTAssertEqual(s.viewer.target?.relative, "b.md")

        s.openFile(root: dir.path, relative: "c.md", pin: true)          // clique duplo: aba fixa
        XCTAssertEqual(s.tabs.tabs.count, 2)
        s.openFile(root: dir.path, relative: "d.md")
        XCTAssertEqual(s.tabs.tabs.count, 2, "a prévia (b) virou d; a fixa (c) continua")
        XCTAssertEqual(s.tabs.tabs.map { $0.store.target?.relative }, ["d.md", "c.md"])
        XCTAssertEqual(s.tabs.tabs.map(\.pinned), [false, true])

        await settle { s.viewer.state == .loaded }
        s.viewer.edit("novo\n")          // editar fixa a prévia
        for _ in 0..<50 where s.tabs.tabs[0].pinned == false { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(s.tabs.tabs[0].pinned)
        s.openFile(root: dir.path, relative: "a.md")
        XCTAssertEqual(s.tabs.tabs.count, 3, "sem aba de prévia livre, abre uma nova")

        s.tabs.cycle(1); XCTAssertEqual(s.tabs.active?.id, s.tabs.tabs[0].id)
        s.tabs.closeAll(); XCTAssertTrue(s.tabs.isEmpty)
    }

    func testEditorHiddenKeepsTabsButLeavesTheTerminalAlone() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "um\n".write(to: dir.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let s = shell(); s.setFullscreen(true)
        XCTAssertEqual(FullscreenKeys.action(keyCode: 42, mods: .command, chars: "\\", terminalFocused: true), .toggleEditor)
        s.toggleEditor(); XCTAssertFalse(s.editorHidden, "sem nada aberto não há o que esconder")
        s.openFile(root: dir.path, relative: "a.md")
        s.toggleEditor(); XCTAssertTrue(s.editorHidden); XCTAssertEqual(s.viewerScope, .none); XCTAssertFalse(s.tabs.isEmpty)
        s.toggleEditor(); XCTAssertEqual(s.viewerScope, .file)
        s.toggleEditor(); s.openFile(root: dir.path, relative: "a.md"); XCTAssertFalse(s.editorHidden, "abrir um arquivo mostra o painel")
        s.tabs.closeAll()
    }

    func testPillNeverShowsTheFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "um\n".write(to: dir.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let s = shell()
        s.viewer.open(FileTarget(root: dir.path, relative: "a.md"))
        await settle { s.viewer.state == .loaded }
        XCTAssertEqual(s.viewerScope, .none, "ler e editar é no app: fora da tela cheia a pílula não mostra o arquivo")
    }

    func testShowingATerminalClosesTheFileOrDiffInFront() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "um\n".write(to: dir.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let s = shell(); s.setFullscreen(true)
        s.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        s.openTerminal(.shell, in: dir.path)
        let t = try XCTUnwrap(s.terminal)

        s.openFile(root: dir.path, relative: "a.md")
        await settle { s.viewer.state == .loaded }
        XCTAssertEqual(s.viewerScope, .file)
        s.showTerminal(t)          // na tela cheia o terminal já está ao lado: trazê-lo de volta não fecha o arquivo
        XCTAssertEqual(s.viewerScope, .file); XCTAssertTrue(s.viewer.isOpen)
        s.closeViewer(); await settle { !s.viewer.isOpen }
        XCTAssertEqual(s.viewerScope, .none)

        s.openDiff(DiffTarget(repo: dir.path, path: "a.md", untracked: true))
        XCTAssertEqual(s.viewerScope, .diff)
        s.showTerminal(t); XCTAssertEqual(s.viewerScope, .diff, "o diff também fica ao lado do terminal")
        s.closeViewer(); XCTAssertNil(s.projectsUI.diff)

        s.openFile(root: dir.path, relative: "a.md"); await settle { s.viewer.state == .loaded }
        s.viewer.edit("alterado\n")
        s.showTerminal(t)
        XCTAssertEqual(s.viewer.banner, nil, "o arquivo com alterações continua aberto ao lado do terminal, sem pergunta")
        XCTAssertTrue(s.viewer.isDirty)
        s.closeViewer(); XCTAssertEqual(s.viewer.banner, .confirmLeave, "fechar o arquivo com alterações pergunta antes")
        s.viewer.resolveLeave(.discard)
        XCTAssertEqual(s.viewerScope, .none)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.md")), "um\n")
        s.terminalList.forEach { s.end($0) }
    }

    func testFoldersAreRememberedPerProject() {
        let s = shell()
        s.toggleFolder(project: "/p1", path: "Sources"); s.toggleFolder(project: "/p1", path: "Sources/UI"); s.toggleFolder(project: "/p2", path: "docs")
        XCTAssertEqual(s.openFolders(of: "/p1"), ["Sources", "Sources/UI"]); XCTAssertEqual(s.openFolders(of: "/p2"), ["docs"])
        s.toggleFolder(project: "/p1", path: "Sources"); XCTAssertEqual(s.openFolders(of: "/p1"), ["Sources/UI"])
    }

    func testChangesOfAProjectExpandItAndSelectsTheChangesSection() {
        let s = shell()
        s.showChanges(of: "/p1")
        XCTAssertEqual(s.projectsUI.expandedProject, "/p1"); XCTAssertTrue(s.projectsUI.changesOpen)
    }

    func testSplitAxisAndSizes() {
        XCTAssertEqual(DetailSplit.axis(width: 1_000), .side)
        XCTAssertEqual(DetailSplit.axis(width: 700), .stack)
        XCTAssertEqual(DetailSplit.clamp(0.1), 0.25); XCTAssertEqual(DetailSplit.clamp(0.9), 0.75)
        XCTAssertEqual(DetailSplit.secondarySize(total: 1_000, fraction: 0.5), 500)
        XCTAssertEqual(DetailSplit.secondarySize(total: 400, fraction: 0.75), 200, "total pequeno: cada painel fica com a metade")
        XCTAssertEqual(DetailSplit.secondarySize(total: 600, fraction: 0.75), 360, "o terminal nunca fica abaixo do mínimo")
    }
}

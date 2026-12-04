import XCTest
import SwiftUI
@testable import Filchr

/// PNG da janela de aplicativo (só com SNAPSHOT_DIR), com um projeto de verdade aberto e um arquivo editável.
@MainActor
final class WindowSnapshotTests: XCTestCase {
    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    func testRenderWindow() async throws {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Filchr")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        try "# CLAUDE.md\n\nRegras do projeto Filchr.\n\n- Responder em português do Brasil.\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "let a = 1\n".write(to: dir.appendingPathComponent("Sources/App.swift"), atomically: true, encoding: .utf8)
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")
        try "# CLAUDE.md\n\nRegras do projeto Filchr.\n\n- Responder em português do Brasil.\n- Nunca incluir Co-Authored-By.\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)

        var list = [dir.path]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 })
        catalog.refresh()
        for _ in 0..<300 where catalog.gitStatus[dir.path] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ws-\(UUID().uuidString)")))
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        shell.projects = catalog
        shell.opener = ProjectOpener(launcher: CommandFileLauncher(terminal: { "x" }, directory: tmp))
        shell.loadSidebar = { false }; shell.saveSidebar = { _ in }          // não mexe nos ajustes de quem roda o teste
        shell.setFullscreen(true)
        shell.revealSidebar()
        shell.showChanges(of: dir.path)
        shell.projectsUI.filesOpen = true
        shell.files.load(root: dir.path)
        shell.openFile(root: dir.path, relative: "CLAUDE.md")
        for _ in 0..<300 where shell.files.listings[dir.path] == nil || shell.viewer.state != .loaded || shell.changes.stats[dir.path] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        shell.viewer.edit(shell.viewer.text + "- Nova regra.\n")

        let store = SessionStore(provider: FakeProvider())
        let host = NSHostingView(rootView: AppWindowRoot(store: store, music: .disabled, modules: nil, shell: shell).frame(width: 1100, height: 680).background(Color(white: 0.1)).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 680)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(700))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/app-window.png"))
    }
}

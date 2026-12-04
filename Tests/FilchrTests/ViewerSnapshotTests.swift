import XCTest
import SwiftUI
@testable import Filchr

/// PNGs do arquivo aberto, do ⌘P e da coluna expandida (só com SNAPSHOT_DIR). Usa um repositório temporário de verdade.
@MainActor
final class ViewerSnapshotTests: XCTestCase {
    /// Espera com `Task.sleep` (e não só girando o RunLoop): o realce de sintaxe volta pela fila principal, que só roda quando o teste a libera.
    private func png(_ view: some View, _ dir: String, _ name: String, w: CGFloat, h: CGFloat) async throws {
        let host = NSHostingView(rootView: view.frame(width: w, height: h).background(Color(white: 0.1)).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(500))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    private func repo() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vs-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("Sources/Filchr/Domain"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("docs"), withIntermediateDirectories: true)
        git(dir, "init", "-q")
        try "# CLAUDE.md\n\nRegras do projeto Filchr.\n\n- Responder em português do Brasil.\n- Rodar swift test antes de cada commit.\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "struct GitStatus {}\n".write(to: dir.appendingPathComponent("Sources/Filchr/Domain/GitStatus.swift"), atomically: true, encoding: .utf8)
        try "let a = 1\n".write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "ok\n".write(to: dir.appendingPathComponent("docs/handoff.md"), atomically: true, encoding: .utf8)
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")
        try "# CLAUDE.md\n\nRegras do projeto Filchr.\n\n- Responder em português do Brasil.\n- Rodar swift test antes de cada commit.\n- Nunca incluir Co-Authored-By em commits.\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "struct GitStatus { var ahead = 0 }\nstruct GitDiff {}\n".write(to: dir.appendingPathComponent("Sources/Filchr/Domain/GitStatus.swift"), atomically: true, encoding: .utf8)
        try "novo\n".write(to: dir.appendingPathComponent("Sources/Filchr/Domain/GitDiff.swift"), atomically: true, encoding: .utf8)
        return dir
    }

    func testRenderViewer() async throws {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let dir = try repo(); defer { try? FileManager.default.removeItem(at: dir) }
        func opened(_ rel: String) async -> FileViewerStore {
            let v = FileViewerStore(); v.open(FileTarget(root: dir.path, relative: rel))
            for _ in 0..<200 where v.state == .loading || v.state == .idle { try? await Task.sleep(for: .milliseconds(10)) }
            return v
        }
        // 1. aberto, já editável, com alterações
        let v = await opened("CLAUDE.md"); v.edit(v.text + "- Nova regra digitada.\n")
        try await png(FileView(viewer: v, onClose: {}).padding(12), out, "file-editing", w: 640, h: 280)
        // 2. conflito: o Claude mexeu no arquivo enquanto havia alterações
        let c = await opened("CLAUDE.md"); c.edit("# meu texto\n")
        try "# do claude\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        c.save(); for _ in 0..<200 where c.banner == nil { try? await Task.sleep(for: .milliseconds(10)) }
        try await png(FileView(viewer: c, onClose: {}).padding(12), out, "file-conflict", w: 640, h: 280)
        // 3. binário
        try Data([0, 1, 2, 0]).write(to: dir.appendingPathComponent("logo.png"))
        let b = await opened("logo.png")
        try await png(FileView(viewer: b, onClose: {}).padding(12), out, "file-binary", w: 640, h: 240)
        // 3b. código colorido: Swift no tema padrão e Markdown no tema claro
        let sw = await opened("Sources/Filchr/Domain/GitStatus.swift")
        sw.edit("// O que mudou numa pasta\nimport Foundation\n\nstruct GitStatus: Equatable {\n    var changes: [GitChange] = []\n    let note = \"olá, \\(name)\"\n    var changed: Int { changes.count } // total\n    func run() -> Bool { return true }\n}\n")
        try await png(FileView(viewer: sw, onClose: {}, themeOverride: SyntaxThemes.theme(id: "filchr")).padding(12), out, "file-swift-colored", w: 640, h: 280)
        let md = await opened("CLAUDE.md")
        try await png(FileView(viewer: md, onClose: {}, themeOverride: SyntaxThemes.theme(id: "papel")).padding(12), out, "file-md-light", w: 640, h: 240)
        // 4. ⌘P
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("nq-\(UUID().uuidString)")))
        shell.files.load(root: dir.path)
        for _ in 0..<200 where shell.files.listings[dir.path] == nil { try? await Task.sleep(for: .milliseconds(10)) }
        try await png(QuickOpenView(shell: shell, files: shell.files, root: dir.path), out, "quick-open", w: 760, h: 360)
    }

    func testRenderExpandedColumn() async throws {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let dir = try repo(); defer { try? FileManager.default.removeItem(at: dir) }
        var list = [dir.path]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 })
        catalog.refresh()
        for _ in 0..<300 where catalog.gitStatus[dir.path] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString)")))
        shell.showChanges(of: dir.path)
        shell.projectsUI.filesOpen = true
        shell.toggleFolder(project: dir.path, path: "Sources"); shell.toggleFolder(project: dir.path, path: "Sources/Filchr")
        shell.files.load(root: dir.path)
        for _ in 0..<300 where shell.files.listings[dir.path] == nil || shell.changes.stats[dir.path] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        let store = SessionStore(provider: FakeProvider())
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("op-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let opener = ProjectOpener(launcher: CommandFileLauncher(terminal: { "x" }, directory: tmp))
        try await png(ProjectsPanel(catalog: catalog, store: store, opener: opener, shell: shell, showsChips: false, compact: false).padding(12), out, "column-expanded", w: 340, h: 560)
    }
}

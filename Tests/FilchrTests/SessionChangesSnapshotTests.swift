import XCTest
import SwiftUI
@testable import Filchr

/// PNGs da seção "Sessão" na coluna e na aba da pílula, e do "±N" na linha da sessão (só com SNAPSHOT_DIR). Usa um repositório e retratos de verdade.
@MainActor
final class SessionChangesSnapshotTests: XCTestCase {
    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }
    private func write(_ dir: URL, _ rel: String, _ text: String) throws {
        let url = dir.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func png(_ view: some View, _ dir: String, _ name: String, w: CGFloat, h: CGFloat) async throws {
        let host = NSHostingView(rootView: view.frame(width: w, height: h).background(Color(white: 0.1)).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(600))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testRenderSessionSection() async throws {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let objects = FileManager.default.temporaryDirectory.appendingPathComponent("scs-objs-\(UUID().uuidString)")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Filchr")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: objects) }
        git(dir, "init", "-q", "-b", "main")          // o nome do ramo aparece na imagem: não pode depender da configuração do Mac
        try write(dir, "CLAUDE.md", "# CLAUDE.md\n\nRegras.\n"); try write(dir, "Sources/App.swift", "let a = 1\n"); try write(dir, "README.md", "# Filchr\n")
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")

        let fixed = Date(timeIntervalSince1970: 1_791_000_000)          // o horário que aparece na legenda: fixo
        SessionChangesPresentation.timeZone = TimeZone(identifier: "UTC")!
        addTeardownBlock { SessionChangesPresentation.timeZone = .current }
        let sessions = SessionChangesStore(storeURL: nil, root: objects, now: { fixed })
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("sc-\(UUID().uuidString)")), sessionChanges: sessions)
        let store = SessionStore(provider: FakeProvider())
        let session = AgentSession(id: "s1", project: "Filchr", cwd: dir.path, status: .working, startedAt: fixed, updatedAt: .now)
        store.apply(.upsert(session))
        sessions.observe([session])
        for _ in 0..<300 where sessions.baselines["s1"] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        // o Claude trabalha na sessão: edita, cria e apaga arquivos (e comita um deles)
        try write(dir, "CLAUDE.md", "# CLAUDE.md\n\nRegras.\n- Nova regra.\n"); try write(dir, "Sources/Novo.swift", "struct Novo {}\n")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("README.md"))
        try write(dir, "Sources/App.swift", "let a = 2\nlet b = 3\n"); git(dir, "add", "Sources/App.swift"); git(dir, "commit", "-q", "-m", "claude")
        var done = session; done.status = .done
        store.apply(.upsert(done)); sessions.observe([done])
        for _ in 0..<300 where sessions.results["s1"] == nil { try? await Task.sleep(for: .milliseconds(20)) }

        var list = [dir.path]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 })
        catalog.refresh()
        for _ in 0..<300 where catalog.gitStatus[dir.path] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("so-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        shell.projects = catalog; shell.opener = ProjectOpener(launcher: CommandFileLauncher(terminal: { "x" }, directory: tmp))
        shell.showChanges(of: dir.path); shell.projectsUI.sessionOpen = true
        for _ in 0..<300 where shell.changes.stats[dir.path] == nil { try? await Task.sleep(for: .milliseconds(20)) }
        try await png(ProjectsPanel(catalog: catalog, store: store, opener: shell.opener!, shell: shell, showsChips: false, compact: false).padding(12), out, "session-column", w: 360, h: 420)

        // o "±N" na linha da sessão
        try await png(SessionRow(session: done, store: store).environment(\.shell, shell).padding(8), out, "session-row-chip", w: 460, h: 70)

        // A pílula como você a vê: dois terminais abertos (fileira de terminais) e a lista de projetos com o ↗ que abre o app, na altura que o app calcula.
        shell.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        let names = ["Hoodie+", "Development"].map { FileManager.default.temporaryDirectory.appendingPathComponent("chips-\(UUID().uuidString)").appendingPathComponent($0) }
        for n in names { try FileManager.default.createDirectory(at: n, withIntermediateDirectories: true); shell.openTerminal(.claude, in: n.path) }
        addTeardownBlock { shell.terminalList.forEach { shell.end($0) } }
        shell.hideTerminal()
        shell.projectsUI.expandedProject = nil
        let height = PanelHeights.projects(catalog: catalog, ui: shell.projectsUI, hasChips: true)
        try await png(VStack(spacing: 6) {
            Color.white.opacity(0.08).frame(height: NotchLayout.tabBar).clipShape(RoundedRectangle(cornerRadius: 9))
            ProjectsPanel(catalog: catalog, store: store, opener: shell.opener!, shell: shell).frame(height: height)
        }.padding(.horizontal, NotchLayout.edge).padding(.top, 6), out, "projects-pill", w: 460, h: height + NotchLayout.tabBar + 22)
    }
}

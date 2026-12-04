import AppKit
import SwiftUI
import XCTest
@testable import Filchr

/// A casca com o módulo de Notas: aba, tamanho da pílula e captura.
@MainActor
final class NotesShellTests: XCTestCase {
    private let notch = NotchMetrics(width: 190, height: 32)

    private func rig() -> (store: SessionStore, registry: ModuleRegistry, shell: ShellState) {
        let store = SessionStore(provider: FakeProvider())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-shell-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let notes = NoteStore(dir: dir)
        let registry = ModuleRegistry.standard(store: store, music: .disabled, defaults: ScratchDefaults.make("shell"), notes: true)
        return (store, registry, ShellState(notes: notes))
    }

    func testNotesTabDoesNotDependOnMusic() {
        let r = rig()
        let items = NotchTabs.items(modules: r.registry, music: .disabled)
        XCTAssertEqual(items.map(\.title), ["Agentes", "Notas"])
        XCTAssertTrue(NotchTabs.extras(music: .disabled, pending: 0, modules: r.registry, shell: r.shell, sessionsEmpty: true).tabs)
    }

    func testWithoutTheRegistryOrWithNotesOffThereAreNoTabsAndNothingChanges() {
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: nil, sessionsEmpty: true).tabs, "como antes: sem música, sem abas")
        let r = rig()
        r.registry.setEnabled(.notes, false)
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: r.registry, shell: r.shell, sessionsEmpty: true).tabs)
        r.registry.setEnabled(.notes, true)
    }

    func testSelectingNotesSwitchesTheExtrasAndTheSize() {
        let r = rig()
        r.shell.notesSelected = true
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: r.registry, shell: r.shell, sessionsEmpty: true)
        XCTAssertTrue(extras.notes && extras.tabs && !extras.strip && !extras.player)
        let size = NotchLayout().size(.expanded, notch: notch, sessions: [], extras: extras)
        let chrome = notch.height + NotchLayout.listGap + NotchLayout.tabBar + NotchLayout.listGap + (NotchLayout.edge - 2)
        XCTAssertEqual(extras.panelHeight, PanelHeights.notes(mode: .list, active: 0, trashed: 0))
        XCTAssertEqual(size.height, chrome + (extras.panelHeight ?? 0), "o painel pede a altura do conteúdo")
        XCTAssertLessThan(size.height, chrome + NotchLayout.notesPanel, "sem notas, a pílula é menor que o máximo")
        XCTAssertLessThanOrEqual(size.height, NotchLayout.windowSize(notch: notch).height, "cabe na janela fixa")
    }

    /// Abrir a pílula sem nada nos agentes deve já abrir em Notas, na primeira renderização: se a troca fosse feita depois
    /// (num onAppear), a pílula abriria com o tamanho da lista vazia e depois mudaria, e dava um "pulo" visível.
    func testAutoChoiceOpensNotesFromTheFirstRenderWhenThereIsNothingElse() {
        let r = rig()
        XCTAssertEqual(r.shell.choice, .auto)
        XCTAssertTrue(r.shell.showsNotes(sessionsEmpty: true, hasMusic: false))
        XCTAssertTrue(NotchTabs.extras(music: .disabled, pending: 0, modules: r.registry, shell: r.shell, sessionsEmpty: true).notes)
        XCTAssertFalse(r.shell.showsNotes(sessionsEmpty: false, hasMusic: false), "com sessões, a lista de agentes continua sendo a primeira")
        XCTAssertFalse(r.shell.showsNotes(sessionsEmpty: true, hasMusic: true), "com música, também")
    }

    func testExplicitChoiceBeatsTheAutoRule() {
        let r = rig()
        r.shell.choice = .views
        XCTAssertFalse(r.shell.showsNotes(sessionsEmpty: true, hasMusic: false), "escolheu Agentes: respeita")
        r.shell.choice = .notes
        XCTAssertTrue(r.shell.showsNotes(sessionsEmpty: false, hasMusic: true), "escolheu Notas: respeita")
    }

    func testNotesSelectionIsIgnoredWhenTheModuleIsOff() {
        let r = rig()
        r.shell.notesSelected = true
        r.registry.setEnabled(.notes, false)
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: r.registry, shell: r.shell, sessionsEmpty: true).notes)
        r.registry.setEnabled(.notes, true)
    }

    /// Com SNAPSHOT_DIR grava a lista, o editor e a lixeira de Notas.
    func testRenderNotesScreens() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("sem SNAPSHOT_DIR") }
        let r = rig()
        r.shell.notes.create(text: "Rodar a migração só depois do deploy", origin: "Claude Code", pinned: true)
        let soon = r.shell.notes.create(text: "Ligar para o contador sobre a nota fiscal\nPedir a segunda via")
        r.shell.notes.setExpiry(soon.id, in: 2 * 3600)
        r.shell.notes.create(text: "Atalho global para abrir as notas")
        let gone = r.shell.notes.create(text: "Trecho de erro do build")
        r.shell.notes.trash(gone.id)
        r.store.hasTabModules = true; r.store.isExpanded = true
        r.shell.notesSelected = true
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: r.registry, shell: r.shell, sessionsEmpty: true)
        let size = NotchLayout().size(.expanded, notch: notch, sessions: [], extras: extras)
        for (name, start) in [("notes-list", NotesPanelMode.list), ("notes-editor", .editor(soon.id)), ("notes-trash", .trash)] {
            let view = ZStack(alignment: .top) {
                Color(white: 0.16)
                ZStack(alignment: .top) {
                    Color.black
                    VStack(spacing: NotchLayout.listGap) {
                        Color.clear.frame(height: notch.height)
                        Color.white.opacity(0.08).frame(height: NotchLayout.tabBar).clipShape(RoundedRectangle(cornerRadius: 9)).padding(.horizontal, NotchLayout.edge)
                        NotesPanel(notes: r.shell.notes, store: r.store, start: start).frame(height: NotchLayout.notesPanel).padding(.horizontal, NotchLayout.edge)
                    }
                }
                .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 22))
            }
            .frame(width: size.width + 40, height: size.height + 20)
            let renderer = ImageRenderer(content: view); renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let rep = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
            try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}

@MainActor
final class ReachabilityTests: XCTestCase {
    private func session() -> AgentSession {
        AgentSession(id: "s", project: "p", status: .working, startedAt: .now, updatedAt: .now)
    }

    func testWithoutAnyModuleTheIdlePillStaysHiddenAndUnreachable() {
        let s = SessionStore(provider: FakeProvider())
        XCTAssertFalse(s.isReachable)
        s.isExpanded = true
        XCTAssertEqual(s.mode, .hidden, "como sempre foi: sem nada para mostrar, nem o mouse a abre")
    }

    func testWithTheNotesModuleTheIdlePillOpensOnHoverButStaysHiddenWhenClosed() {
        let s = SessionStore(provider: FakeProvider())
        s.hasTabModules = true
        XCTAssertTrue(s.isReachable)
        XCTAssertEqual(s.mode, .hidden, "fechada e ociosa: só o notch")
        s.isExpanded = true
        XCTAssertEqual(s.mode, .expanded)
        s.collapse()
        XCTAssertEqual(s.mode, .hidden)
    }

    func testSessionsBehaveAsBeforeWithTheModuleOn() {
        let s = SessionStore(provider: FakeProvider())
        s.hasTabModules = true
        s.apply(.upsert(session()))
        XCTAssertEqual(s.mode, .extended)
    }
}

@MainActor
final class ProjectsShellTests: XCTestCase {
    private func rig() -> (SessionStore, ModuleRegistry, ShellState) {
        let store = SessionStore(provider: FakeProvider())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ps-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let registry = ModuleRegistry.standard(store: store, music: .disabled, defaults: ScratchDefaults.make("ps"), notes: true, projects: true)
        return (store, registry, ShellState(notes: NoteStore(dir: dir)))
    }

    func testProjectsTabAppearsAfterNotesAndOpensItsPanelWithTheRightSize() {
        let (_, registry, shell) = rig()
        XCTAssertEqual(NotchTabs.items(modules: registry, music: .disabled).map(\.title), ["Agentes", "Notas", "Projetos"])
        shell.choice = .projects
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: registry, shell: shell, sessionsEmpty: false)
        XCTAssertTrue(extras.projects && extras.tabs && !extras.notes)
        let size = NotchLayout().size(.expanded, notch: NotchMetrics(width: 190, height: 32), sessions: [], extras: extras)
        XCTAssertEqual(size.height, 32 + NotchLayout.listGap + NotchLayout.tabBar + NotchLayout.listGap + NotchLayout.projectsPanel + (NotchLayout.edge - 2))
        XCTAssertLessThanOrEqual(size.height, NotchLayout.windowSize(notch: NotchMetrics(width: 190, height: 32)).height, "cabe na janela fixa")
    }

    func testAutoChoiceStillPrefersNotesWhenThereIsNothingElse() {
        let (_, registry, shell) = rig()
        XCTAssertTrue(NotchTabs.extras(music: .disabled, pending: 0, modules: registry, shell: shell, sessionsEmpty: true).notes)
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: registry, shell: shell, sessionsEmpty: true).projects)
    }

    func testTurningTheModuleOffRemovesItsTabAndPanel() {
        let (_, registry, shell) = rig()
        registry.setEnabled(.projects, false)
        shell.choice = .projects
        XCTAssertFalse(NotchTabs.items(modules: registry, music: .disabled).contains { $0.target == .projects })
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: registry, shell: shell, sessionsEmpty: false).projects)
        registry.setEnabled(.projects, true)
    }

    func testOldSettingsFilesDecodeWithProjectDefaults() throws {
        let d = try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500}"#.data(using: .utf8)!)
        XCTAssertTrue(d.projectsEnabled); XCTAssertTrue(d.projectsList.isEmpty); XCTAssertEqual(d.projectsTerminal, "com.apple.Terminal")
    }
}

@MainActor
final class ProjectsRenderTests: XCTestCase {
    /// Com SNAPSHOT_DIR grava a aba Projetos (pastas de mentira).
    func testRenderProjectsTab() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("sem SNAPSHOT_DIR") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: tmp) }
        var list = ["/d/Acme/acme-app", "/d/Hoodie+/api-v2-hoodie-plus"]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 })
        let store = SessionStore(provider: FakeProvider())
        store.hasTabModules = true; store.isExpanded = true
        let notch = NotchMetrics(width: 190, height: 32)
        let size = NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, projects: true))
        let opener = ProjectOpener(launcher: CommandFileLauncher(terminal: { "x" }, directory: tmp))
        let view = ZStack(alignment: .top) {
            Color(white: 0.16)
            ZStack(alignment: .top) {
                Color.black
                VStack(spacing: NotchLayout.listGap) {
                    Color.clear.frame(height: notch.height)
                    Color.white.opacity(0.08).frame(height: NotchLayout.tabBar).clipShape(RoundedRectangle(cornerRadius: 9)).padding(.horizontal, NotchLayout.edge)
                    ProjectsPanel(catalog: catalog, store: store, opener: opener, shell: .placeholder).frame(height: NotchLayout.projectsPanel).padding(.horizontal, NotchLayout.edge)
                }
            }
            .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 22))
        }
        .frame(width: size.width + 40, height: size.height + 20)
        let renderer = ImageRenderer(content: view); renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let rep = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
        try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("projects-tab.png"))
    }
}

@MainActor
final class NoteTextEditorHandleTests: XCTestCase {
    /// Reproduz o bug: o pai redesenha e entrega ao campo um handle NOVO; sem religar, "salvar" lia texto vazio e a nota nunca nascia.
    func testANewHandleAfterARedrawStillSeesTheTypedText() throws {
        let first = NoteTextHandle(), second = NoteTextHandle()
        func editor(_ h: NoteTextHandle) -> NoteTextEditor { NoteTextEditor(initialText: "", handle: h, onPause: {}, onFocusChange: { _ in }, onEscape: {}) }
        let host = NSHostingView(rootView: editor(first))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; host.layoutSubtreeIfNeeded()
        let tv = try XCTUnwrap(first.textView); tv.string = "nota nova"
        XCTAssertEqual(first.text, "nota nova")
        host.rootView = editor(second); host.layoutSubtreeIfNeeded()
        XCTAssertEqual(second.text, "nota nova", "o handle novo precisa apontar para o mesmo campo")
    }
}

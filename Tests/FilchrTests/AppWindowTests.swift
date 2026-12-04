import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class AppWindowTests: XCTestCase {
    private func shell() -> ShellState {
        ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("aw-\(UUID().uuidString)")))
    }

    func testFullscreenIsTheAppWindowAndKeepsThePillAtTheNotch() {
        let s = shell()
        var events: [Bool] = []
        s.onFullscreenChange = { events.append($0) }
        s.setFullscreen(true)
        XCTAssertTrue(s.isFullscreen)
        s.setFullscreen(true)          // o botão da pílula com a janela já aberta: traz para a frente
        XCTAssertEqual(events, [true, true])
        s.setFullscreen(false)
        XCTAssertEqual(events, [true, true, false]); XCTAssertFalse(s.isFullscreen)
    }

    func testThePillDoesNotShowTheTerminalWhileTheWindowHasIt() {
        let s = shell()
        s.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        s.openTerminal(.shell, in: NSTemporaryDirectory())
        XCTAssertTrue(NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true).terminal, "sem a janela, a pílula mostra o terminal")
        s.setFullscreen(true)
        XCTAssertFalse(NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true).terminal, "uma view de terminal só cabe numa janela")
        s.setFullscreen(false)
        XCTAssertTrue(NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: s, sessionsEmpty: true).terminal)
        s.terminalList.forEach { s.end($0) }
    }

    func testLeavingTheWindowWithUnsavedChangesAsksFirst() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "um\n".write(to: dir.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let s = shell()
        s.setFullscreen(true)
        s.openFile(root: dir.path, relative: "a.md")
        for _ in 0..<200 where s.viewer.state != .loaded { try? await Task.sleep(for: .milliseconds(10)) }
        s.viewer.edit("alterado\n")
        s.setFullscreen(false)
        XCTAssertTrue(s.isFullscreen, "com alterações, a janela não fecha")
        XCTAssertEqual(s.viewer.banner, .confirmLeave)
        s.viewer.resolveLeave(.discard)
        s.setFullscreen(false)
        XCTAssertFalse(s.isFullscreen)
    }

    func testWindowKeys() {
        func act(_ key: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String?, term: Bool = false) -> FullscreenAction {
            FullscreenKeys.action(keyCode: key, mods: mods, chars: chars, terminalFocused: term, fullscreen: true)
        }
        XCTAssertEqual(act(13, [.command, .shift], "w"), .closeWindow)
        XCTAssertEqual(act(13, .command, "w"), .closeCurrent, "o ⌘W continua fechando o terminal")
        XCTAssertEqual(act(53, [], nil), .none, "na janela o Esc sem nada aberto não sai de lugar nenhum")
        XCTAssertEqual(act(53, .command, nil), .none)
        XCTAssertEqual(act(3, [.command, .shift], "f"), .none)
        XCTAssertEqual(act(35, .command, "p"), .openQuickOpen, "o resto das teclas vale igual")
        XCTAssertEqual(act(1, .command, "s"), .none, "sem arquivo aberto o ⌘S não é do Filchr")
    }

    func testControllerOpensAndClosesTheWindowAndRestoresThePolicy() {
        let s = shell()
        let c = AppWindowController(store: SessionStore(provider: FakeProvider()), music: .disabled, modules: nil, shell: s)
        var policies: [NSApplication.ActivationPolicy] = []
        c.setPolicy = { policies.append($0) }; c.activateApp = {}
        c.frameAutosaveName = nil; c.installsMenu = false
        s.onFullscreenChange = { on in if on { c.show() } else { c.closeFromShell() } }
        s.setFullscreen(true)
        XCTAssertEqual(policies, [.regular]); XCTAssertNotNil(c.window)
        XCTAssertTrue(c.window?.styleMask.contains(.resizable) == true); XCTAssertTrue(c.window?.styleMask.contains(.miniaturizable) == true)
        XCTAssertEqual(c.window?.minSize, NSSize(width: 760, height: 460))
        s.setFullscreen(false)
        XCTAssertEqual(policies, [.regular, .accessory], "ao fechar, o Filchr volta a ser só o notch")
        XCTAssertFalse(c.isOpen)
        XCTAssertNil(c.window?.contentView, "fechada, a janela larga o conteúdo (hover e terminal saem junto)")
        s.setFullscreen(true)
        XCTAssertNotNil(c.window?.contentView, "e ao reabrir recria")
        s.setFullscreen(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    func testMenuHasTheAppMenusAndItsShortcuts() {
        let s = shell()
        let c = AppWindowController(store: SessionStore(provider: FakeProvider()), music: .disabled, modules: nil, shell: s)
        let menu = AppMenu.build(target: c)
        XCTAssertEqual(menu.items.map(\.title), ["Filchr", "Arquivo", "Editar", "Janela"])
        func item(_ m: String, _ t: String) -> NSMenuItem? { menu.items.first { $0.title == m }?.submenu?.items.first { $0.title == t } }
        XCTAssertEqual(item("Arquivo", "Salvar")?.keyEquivalent, "s")
        XCTAssertEqual(item("Arquivo", "Fechar a janela")?.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertEqual(item("Editar", "Copiar")?.action, #selector(NSText.copy(_:)))
        XCTAssertNil(menu.items.flatMap { $0.submenu?.items ?? [] }.first { $0.keyEquivalent == "w" && $0.keyEquivalentModifierMask == .command }, "o ⌘W é do terminal")
        XCTAssertFalse(c.validateMenuItem(item("Arquivo", "Salvar")!), "sem arquivo aberto o Salvar fica desativado")
        XCTAssertFalse(c.validateMenuItem(item("Arquivo", "Abrir arquivo…")!), "sem projeto em uso não há onde abrir")
        XCTAssertTrue(c.validateMenuItem(item("Arquivo", "Fechar a janela")!))
    }
}

/// A moldura da janela (como no Zen): os botões do macOS moram na barra lateral; compacta, ela some e surge flutuando na borda esquerda.
final class WindowChromeTests: XCTestCase {
    func testTheSidebarHidesItselfInANarrowWindowButTheChoiceStays() {
        XCTAssertTrue(WindowChrome.sidebarShown(open: true, windowWidth: 900))
        XCTAssertFalse(WindowChrome.sidebarShown(open: true, windowWidth: 899))
        XCTAssertFalse(WindowChrome.sidebarShown(open: false, windowWidth: 1500))
    }

    func testTheWindowButtonsLiveOnTheSidebarAndShowOnlyWithIt() {
        func v(_ side: Bool, _ fs: Bool = false) -> Bool { WindowChrome.lightsVisible(sidebarVisible: side, nativeFullScreen: fs) }
        XCTAssertTrue(v(true)); XCTAssertTrue(v(false, true))
        XCTAssertFalse(v(false), "barra compacta e escondida: os botões somem da janela")
    }

    func testTheCompactSidebarOpensAtTheLeftEdgeAndClosesWithSlack() {
        let w: CGFloat = 260, away = w + WindowChrome.floatMargin * 2 + WindowChrome.revealSlack
        func r(_ cur: Bool, _ x: CGFloat?) -> Bool { WindowChrome.revealed(current: cur, mouseX: x, sidebarWidth: w) }
        XCTAssertTrue(r(false, 0)); XCTAssertTrue(r(false, WindowChrome.revealEdge))
        XCTAssertFalse(r(false, WindowChrome.revealEdge + 1), "longe da borda: não abre")
        XCTAssertTrue(r(true, w), "aberta, sobre a barra: fica")
        XCTAssertTrue(r(true, away)); XCTAssertFalse(r(true, away + 1), "saiu com folga: fecha")
        XCTAssertFalse(r(true, nil)); XCTAssertFalse(r(false, nil), "mouse fora da janela: fecha")
    }

    func testTheSidebarStartsOnForEveryoneBecauseTheSessionsLiveThere() throws {
        XCTAssertTrue(LayoutSettings().appSidebarOpen)
        XCTAssertTrue(try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500, "fullscreenSidebarOpen": false}"#.data(using: .utf8)!).appSidebarOpen, "a chave antiga não vale: agora a barra leva as sessões")
        var s = LayoutSettings(); s.appSidebarOpen = false
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).appSidebarOpen, "a última escolha é lembrada")
    }
}

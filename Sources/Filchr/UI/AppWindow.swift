import AppKit
import SwiftUI

/// O conteúdo da janela de aplicativo: a tela cheia sobre o fundo translúcido do tema do terminal (os mesmos Ajustes de opacidade e desfoque da pílula).
struct AppWindowRoot: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var music: MusicStore
    let modules: ModuleRegistry?
    @ObservedObject var shell: ShellState
    @ObservedObject private var prefs = Preferences.shared

    var body: some View {
        let s = prefs.settings
        ZStack {
            TranslucentBackground(color: Color(nsColor: TerminalTheme.color(shell.appearance.theme.background)), opacity: Appearance.clampOpacity(s.surfaceOpacity), blur: s.surfaceBlurAmount)
            if let art = music.windowBackdrop(settings: s) { WindowCoverBackdrop(artwork: art, dim: s.musicWindowBackdropDim, sharpness: s.musicWindowBackdropSharpness).ignoresSafeArea() }
            FullscreenView(store: store, shell: shell, music: music)
        }
        .animation(.easeInOut(duration: 0.6), value: music.windowBackdrop(settings: s)?.url)
        .environment(\.layout, NotchLayout(s)).environment(\.modules, modules).environment(\.shell, shell)
        .environment(\.hoverHost, 1)
        .hoverSpaceFillingWindow()
    }
}

extension View {
    /// O espaço de coordenadas do hover da janela, começando NO TOPO da janela. A ordem importa: com `.ignoresSafeArea()` antes de `.coordinateSpace`,
    /// a origem ficava abaixo da barra de título (32 pt) e toda área clicável parecia 32 pt acima de onde está (o hover "pegava fora do botão").
    func hoverSpaceFillingWindow() -> some View {
        coordinateSpace(name: HoverField.space).ignoresSafeArea()
    }
}

/// A moldura da janela de aplicativo, como no Zen: a barra lateral é fixa (ancorada, empurra o conteúdo) ou compacta (escondida de verdade). Compacta, ela
/// aparece flutuando quando o mouse encosta na borda esquerda, e os botões da janela moram nela (somem junto). Regras puras (a janela e a tela as usam).
enum WindowChrome {
    /// Abaixo desta largura a barra lateral não fica fixa (a escolha do usuário continua guardada).
    static let sidebarMinWindow: CGFloat = 900
    /// O espaço que a barra reserva, no topo e à esquerda, para os três botões.
    static let lightsReserve: CGFloat = 78
    static let barHeight: CGFloat = 30
    /// A faixa da borda esquerda que abre a barra compacta, a margem da barra flutuante e a folga antes de ela fechar (o mouse não pode "escapar" por um pixel).
    static let revealEdge: CGFloat = 6, floatMargin: CGFloat = 6, revealSlack: CGFloat = 28

    /// Quanto os botões descem e vão para dentro quando a barra flutua (o cartão tem margem e borda; colados na quina ficavam estranhos). y cresce para cima.
    static let floatingLightsOffset = CGSize(width: 10, height: -9)

    /// A barra está fixa (ancorada ao lado do conteúdo)?
    static func sidebarShown(open: Bool, windowWidth: CGFloat) -> Bool { open && windowWidth >= sidebarMinWindow }

    /// O estado da barra flutuante (modo compacto): abre quando o mouse encosta na borda esquerda e fecha quando ele sai da barra (com folga). nil = mouse fora da janela.
    static func revealed(current: Bool, mouseX: CGFloat?, sidebarWidth: CGFloat) -> Bool {
        guard let x = mouseX, x >= 0 else { return false }
        if current { return x <= sidebarWidth + floatMargin * 2 + revealSlack }
        return x <= revealEdge
    }

    /// Os botões do macOS à vista: moram na barra lateral, então só com ela à vista (fixa ou flutuante), ou na tela cheia nativa (o sistema cuida deles).
    static func lightsVisible(sidebarVisible: Bool, nativeFullScreen: Bool) -> Bool { sidebarVisible || nativeFullScreen }
}

extension HoverHostingView {
    /// O retângulo que o sistema aceita como área de cursor, ou nil. O AppKit LANÇA uma exceção (e o app cai) para retângulo vazio, nulo,
    /// com número inválido ou fora da view: uma área clicável que o layout esvaziou ou rolou para fora não pode chegar até lá.
    static func cursorRect(for frame: CGRect, in bounds: CGRect, flipped: Bool) -> NSRect? {
        guard !frame.isNull, !frame.isInfinite,
              [frame.minX, frame.minY, frame.width, frame.height, bounds.width, bounds.height].allSatisfy({ $0.isFinite }) else { return nil }
        let r = flipped ? frame : NSRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
        let clipped = r.intersection(bounds)
        guard !clipped.isNull, !clipped.isEmpty, clipped.width >= 1, clipped.height >= 1 else { return nil }
        return clipped
    }
}

/// A view que hospeda a janela: o cursor vem das áreas de cursor do SISTEMA (sobre cada área clicável, a mãozinha), não de um relógio.
/// Numa janela ativa o macOS devolve o cursor à seta a cada movimento; um relógio que o pusesse de volta faria o cursor piscar.
final class HoverHostingView<Content: View>: NSHostingView<Content> {
    /// Qual hospedeiro é este (1 = janela de arquivos, 2 = janela de Repos): as áreas de cursor são só as dele.
    var host = 1
    override func resetCursorRects() {
        super.resetCursorRects()
        for (frame, kind) in HoverField.shared.pointerRects(host: host) {
            guard let r = Self.cursorRect(for: frame, in: bounds, flipped: isFlipped) else { continue }
            addCursorRect(r, cursor: kind.cursor)
        }
    }
}

/// Faixa que arrasta a janela (e dá zoom no duplo clique), como a barra de título. Só se usa onde não há botão por cima.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { super.mouseDown(with: event) }
        }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// A tela cheia como janela de aplicativo (ADR 2026-10-08): janela do macOS com o mesmo conteúdo da tela cheia, Dock e ⌘Tab enquanto está aberta
/// e o menu do app. Fechar a janela não encerra os terminais: o estado é da casca e a pílula volta ao notch.
@MainActor
final class AppWindowController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    /// O mouse está sobre uma janela (a de arquivos ou a de Repos): o hover (e o cursor) vêm dela, e a pílula não mexe neles.
    /// Cada janela se registra pelo seu número de hospedeiro (1 = arquivos, 2 = Repos).
    nonisolated(unsafe) private static var mouseOwners: Set<Int> = []
    nonisolated static var ownsMouse: Bool { !mouseOwners.isEmpty }
    nonisolated static func ownsMouse(host: Int) -> Bool { mouseOwners.contains(host) }
    nonisolated static func setOwnsMouse(_ on: Bool, host: Int) { if on { mouseOwners.insert(host) } else { mouseOwners.remove(host) } }

    private let store: SessionStore
    private let music: MusicStore
    private let modules: ModuleRegistry?
    private let shell: ShellState
    private(set) var window: NSWindow?
    private var hoverTimer: Timer?
    private var cursorRectsPending = false
    private var closingFromShell = false

    /// Trocar a política de ativação e ativar o app: os testes trocam por funções vazias para não mexer no Dock do executor.
    var setPolicy: (NSApplication.ActivationPolicy) -> Void = { NSApp.setActivationPolicy($0) }
    var activateApp: () -> Void = { NSApp.activate(ignoringOtherApps: true) }
    var frameAutosaveName: String? = "FilchrAppWindow"
    var installsMenu = true
    var openSettings: () -> Void = {}

    init(store: SessionStore, music: MusicStore, modules: ModuleRegistry?, shell: ShellState) {
        self.store = store; self.music = music; self.modules = modules; self.shell = shell
    }

    var isOpen: Bool { window?.isVisible == true }

    // MARK: abrir e fechar

    func show() {
        if window == nil { window = makeWindow() }
        guard let w = window else { return }
        if w.contentView == nil { w.contentView = makeContent() }          // fechada, a janela larga o conteúdo (abaixo)
        setPolicy(.regular)
        if installsMenu { NSApp.mainMenu = AppMenu.build(target: self); NSApp.windowsMenu = NSApp.mainMenu?.items.last?.submenu }
        activateApp()
        w.makeKeyAndOrderFront(nil)
        startHover()
    }

    /// A casca saiu da tela cheia: fecha a janela sem perguntar de novo (a casca já perguntou se havia alterações).
    func closeFromShell() {
        closingFromShell = true
        window?.close()
        closingFromShell = false
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Filchr"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 760, height: 460)
        w.collectionBehavior = [.fullScreenPrimary]
        w.delegate = self
        w.contentView = makeContent()
        if let name = frameAutosaveName {
            if !w.setFrameUsingName(name) { w.center() }
            w.setFrameAutosaveName(name)
        } else { w.center() }
        return w
    }

    private func makeContent() -> NSView { HoverHostingView(rootView: AppWindowRoot(store: store, music: music, modules: modules, shell: shell)) }

    // MARK: NSWindowDelegate

    /// Com alterações não salvas, o botão de fechar pergunta antes (o aviso aparece no arquivo) e a janela fica aberta.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if shell.tabs.anyDirty { shell.askAboutUnsavedTab(); return false }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        stopHover()
        if shell.isFullscreen, !closingFromShell { closingFromShell = true; shell.setFullscreen(false); closingFromShell = false }
        // Fechada, a janela larga o conteúdo: as áreas de hover e o terminal que ela hospedava saem junto (a pílula volta a ter o terminal).
        (notification.object as? NSWindow)?.contentView = nil
        setPolicy(.accessory)
    }

    // MARK: hover e cursor

    private func startHover() {
        stopHover()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        HoverField.shared.onPointerFramesChange = { [weak self] in self?.invalidateCursorRects() }
        invalidateCursorRects()
    }

    /// As áreas clicáveis mudaram (layout, rolagem): o sistema refaz as áreas de cursor no próximo ciclo (várias mudanças viram uma).
    private func invalidateCursorRects() {
        guard !cursorRectsPending else { return }
        cursorRectsPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cursorRectsPending = false
                if let v = self.window?.contentView { self.window?.invalidateCursorRects(for: v) }
            }
        }
    }

    private func stopHover() {
        hoverTimer?.invalidate(); hoverTimer = nil
        if Self.ownsMouse(host: 1) { Self.setOwnsMouse(false, host: 1); HoverField.shared.update(mouse: nil) }
        HoverField.shared.onPointerFramesChange = nil
        if let w = window, lightsShown == false { for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(kind)?.isHidden = false } }
        lightsShown = nil
    }

    /// Alimenta o hover dos itens com a posição do mouse na janela (a mesma maneira da pílula). O cursor não é daqui: vem das áreas de cursor do sistema.
    private func tick() {
        guard let w = window, w.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let over = w.frame.contains(mouse) && NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0) == w.windowNumber
        Self.setOwnsMouse(over, host: 1)
        let field = HoverField.shared
        if over { field.update(mouse: HoverField.contentPoint(screenMouse: mouse, panelFrame: w.frame), host: 1) }
        else if field.mouse != nil, field.mouseHost == 1 { field.update(mouse: nil) }
        applyLights(w)
    }

    private var lightsShown: Bool?
    private var lightsHome: [NSWindow.ButtonType: NSPoint] = [:]

    /// Mostra ou esconde os três botões do macOS conforme a regra da moldura e, com a barra flutuando, os afasta da borda do cartão (só mexe quando muda).
    private func applyLights(_ w: NSWindow) {
        let docked = WindowChrome.sidebarShown(open: shell.sidebarOpen, windowWidth: w.frame.width)
        let floating = !docked && shell.sidebarRevealed
        let visible = WindowChrome.lightsVisible(sidebarVisible: docked || shell.sidebarRevealed, nativeFullScreen: w.styleMask.contains(.fullScreen))
        let offset = floating ? WindowChrome.floatingLightsOffset : .zero
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = w.standardWindowButton(kind) else { continue }
            if lightsHome[kind] == nil { lightsHome[kind] = b.frame.origin }
            let home = lightsHome[kind]!
            let want = NSPoint(x: home.x + offset.width, y: home.y + offset.height)
            if b.frame.origin != want { b.setFrameOrigin(want) }
            if b.isHidden == visible { b.isHidden = !visible }
        }
        lightsShown = visible
    }

    // MARK: ações do menu

    @objc func showSettings(_ sender: Any?) { openSettings() }
    @objc func showShortcuts(_ sender: Any?) { SettingsPageRequest.shared.page = .shortcuts; openSettings() }
    @objc func saveFile(_ sender: Any?) { shell.viewer.save() }
    @objc func openQuickOpen(_ sender: Any?) { shell.openQuickOpen() }
    @objc func showChanges(_ sender: Any?) { shell.showChangesOfCurrentProject() }
    @objc func closeWindow(_ sender: Any?) { window?.performClose(sender) }
    @objc func findInView(_ sender: Any?) { if shell.viewerScope == .file { FileEditorRegistry.showFind() } else { shell.openFind() } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(saveFile(_:)): return shell.viewer.canEdit && shell.viewer.isDirty
        case #selector(openQuickOpen(_:)), #selector(showChanges(_:)): return shell.currentProjectRoot() != nil
        default: return true
        }
    }
}

/// O menu do app, que só existe enquanto a janela está aberta (o app volta a não ter menu ao fechá-la).
/// Os atalhos que a tela cheia já trata (⌘S, ⌘P, ⌘F…) aparecem aqui só para o usuário ver; quem os executa é o monitor de teclas.
@MainActor
enum AppMenu {
    static func build(target: AppWindowController) -> NSMenu {
        let main = NSMenu()
        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, to: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = key.isEmpty ? [] : mods
            item.target = to
            menu.addItem(item)
        }
        func submenu(_ title: String, _ build: (NSMenu) -> Void) {
            let menu = NSMenu(title: title); build(menu)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: ""); holder.submenu = menu
            main.addItem(holder)
        }
        submenu("Filchr") { m in
            add(m, "Sobre o Filchr", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            m.addItem(.separator())
            add(m, "Ajustes…", #selector(AppWindowController.showSettings(_:)), ",", to: target)
            add(m, "Atalhos de teclado", #selector(AppWindowController.showShortcuts(_:)), "/", to: target)
            m.addItem(.separator())
            add(m, "Sair do Filchr", #selector(NSApplication.terminate(_:)), "q")
        }
        submenu("Arquivo") { m in
            add(m, "Salvar", #selector(AppWindowController.saveFile(_:)), "s", to: target)
            add(m, "Abrir arquivo…", #selector(AppWindowController.openQuickOpen(_:)), "p", to: target)
            add(m, "Mudanças do projeto", #selector(AppWindowController.showChanges(_:)), "d", [.command, .shift], to: target)
            m.addItem(.separator())
            add(m, "Fechar a janela", #selector(AppWindowController.closeWindow(_:)), "w", [.command, .shift], to: target)
        }
        submenu("Editar") { m in
            add(m, "Desfazer", Selector(("undo:")), "z")
            add(m, "Refazer", Selector(("redo:")), "z", [.command, .shift])
            m.addItem(.separator())
            add(m, "Recortar", #selector(NSText.cut(_:)), "x")
            add(m, "Copiar", #selector(NSText.copy(_:)), "c")
            add(m, "Colar", #selector(NSText.paste(_:)), "v")
            add(m, "Selecionar tudo", #selector(NSText.selectAll(_:)), "a")
            m.addItem(.separator())
            add(m, "Buscar…", #selector(AppWindowController.findInView(_:)), "f", to: target)
        }
        submenu("Janela") { m in
            add(m, "Minimizar", #selector(NSWindow.performMiniaturize(_:)), "m")
            add(m, "Zoom", #selector(NSWindow.performZoom(_:)))
            m.addItem(.separator())
            add(m, "Trazer tudo para a frente", #selector(NSApplication.arrangeInFront(_:)))
        }
        return main
    }
}

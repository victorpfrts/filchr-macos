import AppKit
import SwiftUI
import Combine

/// Raiz da interface: injeta o layout atual (dos ajustes) no Environment, e tudo se redesenha ao mudar um ajuste.
struct NotchRoot: View {
    @ObservedObject var store: SessionStore
    let notch: NotchMetrics
    var music: MusicStore = .disabled
    var modules: ModuleRegistry? = nil
    var shell: ShellState = .placeholder
    @ObservedObject private var prefs = Preferences.shared
    var body: some View {
        NotchView(store: store, notch: notch, music: music, shell: shell).environment(\.layout, NotchLayout(prefs.settings)).environment(\.modules, modules)
            .coordinateSpace(name: HoverField.space)
    }
}

/// Painel que aceita o foco do teclado (para o campo de texto) sem ativar o app nem tirar o terminal do primeiro plano.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// ⌘V com uma imagem na área de transferência: quem trata devolve true e o ⌘V de texto não acontece.
    var onPasteShortcut: (() -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers == "v", onPasteShortcut?() == true { return true }
        if let action = Self.editAction(mods, event.charactersIgnoringModifiers),
           NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// O app não tem barra de menus com "Editar", que é quem normalmente leva ⌘C/⌘V/⌘A/⌘Z ao campo de texto.
    /// Aqui esses atalhos são enviados direto a quem está com o foco (o editor do campo de texto).
    static func editAction(_ mods: NSEvent.ModifierFlags, _ key: String?) -> Selector? {
        guard let key = key?.lowercased() else { return nil }
        switch (mods, key) {
        case (.command, "c"): return #selector(NSText.copy(_:))
        case (.command, "x"): return #selector(NSText.cut(_:))
        case (.command, "v"): return #selector(NSText.paste(_:))
        case (.command, "a"): return #selector(NSText.selectAll(_:))
        case (.command, "z"): return Selector(("undo:"))
        case ([.command, .shift], "z"): return Selector(("redo:"))
        default: return nil
        }
    }
}

/// Janela transparente de tamanho FIXO colada no topo da tela. Só o desenho SwiftUI cresce e encolhe.
/// Fora da área visível da pílula ela ignora o mouse, então não atrapalha o que está por baixo.
@MainActor
final class NotchPanelController {
    /// Nível da janela da pílula: acima da barra de menus. Diálogos abertos pelo app precisam ficar acima dele (ver FolderPicker).
    static let pillLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    private let store: SessionStore
    private let music: MusicStore
    private let panel: NSPanel
    private let screen: NSScreen
    private let notch: NotchMetrics
    private let hasNotch: Bool
    private var bag = Set<AnyCancellable>()
    private var collapseTask: Task<Void, Never>?
    private var menuTracking = false      // um menu (Enviar ao Claude, Prazo, botão direito) está aberto: ele é outra janela e tira o foco da pílula
    private let modules: ModuleRegistry?
    private let shell: ShellState
    private let appWindow: AppWindowController          // a tela cheia como janela de aplicativo (Ajustes: "Tela cheia")
    private let reposWindow: ReposWindowController          // o Repos (Board, PRs e Pipelines) em janela própria (ADR 2026-11-19)
    private var hoverTimer: Timer?
    private var normalFrame = NSRect.zero          // a janela de sempre, para voltar da tela cheia
    private var keyMonitor: Any?
    private var lastInside = false
    private var trackedRect = NSRect.zero
    private var previousRect = NSRect.zero
    private var rectChangedAt = Date.distantPast

    init(store: SessionStore, music: MusicStore? = nil, modules: ModuleRegistry? = nil, shell: ShellState? = nil) {
        self.store = store
        self.music = music ?? .disabled
        self.modules = modules; self.shell = shell ?? .placeholder
        appWindow = AppWindowController(store: store, music: music ?? .disabled, modules: modules, shell: shell ?? .placeholder)
        reposWindow = ReposWindowController(shell: shell ?? .placeholder)
        screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
        // "Forçar sem notch" (Ajustes ou FILCHR_FORCE_NOTCHLESS=1) desenha a pílula flutuante neste Mac para testar o desenho; vale ao abrir o app.
        let forceNotchless = Preferences.shared.settings.forceNotchless || Legacy.env("FORCE_NOTCHLESS") != nil
        if !forceNotchless, screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            notch = .init(width: screen.frame.width - l.width - r.width, height: screen.safeAreaInsets.top)
            hasNotch = true
        } else {
            // Sem notch (ou forçado): cápsula flutuante abaixo da barra de menus; escondida, não desenha nada.
            notch = .floating(menuBarHeight: FloatingPlacement.menuBarHeight(frame: screen.frame, visibleFrame: screen.visibleFrame))
            hasNotch = false
        }

        // A lista com todas as sessões pode ir até perto da base da tela: a janela (transparente) acompanha essa altura.
        NotchLayout.maxListHeight = max(screen.frame.height - 120, 400)
        var size = NotchLayout.windowSize(notch: notch)
        size.height = max(size.height, NotchLayout.maxListHeight + notch.topInset)
        let f = screen.frame
        panel = KeyablePanel(contentRect: .init(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true         // o hover dos itens precisa dos eventos de movimento
        panel.becomesKeyOnlyIfNeeded = true          // botões não roubam o teclado; só o campo de texto
        panel.level = Self.pillLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = PillHostingView(rootView: NotchRoot(store: store, notch: notch, music: self.music, modules: modules, shell: shell ?? .placeholder))
        host.onPointerMove = { [weak self] in MainActor.assumeIsolated { self?.refreshCursor() } }
        HoverField.shared.onPillFramesChange = { [weak self] in self?.invalidatePillCursorRects() }
        panel.contentView = host
        (panel as? KeyablePanel)?.onPasteShortcut = { [weak self] in
            MainActor.assumeIsolated {
                // Só quando você está digitando na conversa e a área de transferência tem uma imagem (sem texto).
                guard let self, self.store.isTyping, self.store.mode == .conversation, let image = ClipboardImage.capture() else { return false }
                self.store.attachImage(image)          // no limite, o app avisa em vez de anexar (e o ⌘V não vira texto)
                return true
            }
        }

        normalFrame = panel.frame
        appWindow.openSettings = { [weak self] in guard let self else { return }; SettingsWindowController.shared.show(prefs: .shared, store: self.store) }
        self.shell.openReposWindow = { [weak self] in self?.reposWindow.show() }
        self.shell.onFullscreenChange = { [weak self] on in MainActor.assumeIsolated { self?.applyFullscreen(on) } }
        store.openInterceptor = { [weak self] id in MainActor.assumeIsolated { self?.interceptOpen(id) ?? false } }
        TerminalOpener.embeddedFocus = { [weak self] s in self?.focusEmbedded(s) ?? false }

        // Os atalhos valem na tela cheia e também na pílula aberta, desde que o teclado esteja no terminal (ou no trocador).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let w = event.window, w === self.panel || w === self.appWindow.window else { return event }
            return MainActor.assumeIsolated {
                let full = self.shell.isFullscreen
                let inTerminal = w.firstResponder is PillTerminalView
                guard full || self.shell.switcherOpen || self.shell.findOpen || self.shell.historyDrawerOpen || self.shell.quickOpenOpen || (self.store.isExpanded && self.shell.viewerScope != .none) || (self.store.isExpanded && inTerminal) else { return event }
                let action = FullscreenKeys.action(keyCode: event.keyCode, mods: event.modifierFlags.intersection(.deviceIndependentFlagsMask),
                                                   chars: event.charactersIgnoringModifiers, terminalFocused: inTerminal,
                                                   switcherOpen: self.shell.switcherOpen, findOpen: self.shell.findOpen, fullscreen: full,
                                                   fieldFocused: w.firstResponder is NSTextView, historyOpen: self.shell.historyDrawerOpen,
                                                   viewer: self.shell.viewerScope,
                                                   viewerFocused: w.firstResponder != nil && w.firstResponder === FileEditorRegistry.current,
                                                   quickOpenOpen: self.shell.quickOpenOpen, 
                                                   listFocused: self.shell.projectsUI.listFocused && self.shell.projectsKeyHandler != nil)
                return self.perform(action, in: w) ? nil : event
            }
        }
        // Com alterações não salvas num arquivo, a pílula não recolhe sozinha (nem ao tirar o mouse): o texto digitado não se perde.
        self.shell.tabs.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { guard let self else { return }; self.store.keepOpen = self.shell.tabs.anyDirty && !self.shell.isFullscreen }
        }.store(in: &bag)
        store.onAlert = { Self.signal($0) }
        store.$sessions.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &bag)
        store.$musicPill.removeDuplicates().sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &bag)
        store.$isExpanded.removeDuplicates().filter { $0 }.sink { [weak self] _ in          // a pílula abriu: a aba pela urgência (notch novo)
            guard let self else { return }
            let hasRepos = NotchTabs.items(modules: self.modules, music: self.music, newNotch: self.shell.newNotch()).contains { $0.target == .ci }
            self.shell.applyOpeningTab(pending: self.store.pending.count, music: self.music, hasRepos: hasRepos)
            let selection = (self.modules ?? ModuleRegistry.standard(store: self.store, music: self.music)).selection(now: self.store.clock)
            self.shell.captureWingFocus(AlertWing.current(selection, at: Date()))          // desenho B de 2026-11-25: a linha que a asa mostrava acende ao abrir
        }.store(in: &bag)
        refresh()
        panel.orderFrontRegardless()

        // Perdeu o foco do teclado: terminou de digitar. Se o mouse já saiu, recolhe.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.setPanelKey(true) }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.setPanelKey(false) }
        }
        // Menu aberto = o mouse e o foco saem da pílula por um instante, e isso não pode recolhê-la.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTracking = true; self?.collapseTask?.cancel() }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            // Só solta depois do clique ser tratado (a ação do item roda logo após o fim do rastreio).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { self?.menuTracking = false } }
        }
        store.$isTyping.removeDuplicates().sink { [weak self] typing in
            DispatchQueue.main.async {
                guard let self, !typing, !self.lastInside, !self.menuTracking else { return }
                self.store.collapse()
            }
        }.store(in: &bag)

        // Hover por posição do cursor (20x/s). Eventos de mouse/tracking area não chegam de forma confiável
        // na faixa da barra de menus (nem em tela cheia); consultar a posição funciona em todos os casos.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollMouse() }
        }
    }

    private static func signal(_ kind: AlertKind) {
        let name: String = switch kind {
        case .approval: "Ping"
        case .done: "Glass"
        case .tokens, .error: "Basso"
        }
        if Legacy.env("MUTE") == nil, Preferences.shared.settings.soundOn { NSSound(named: name)?.play() }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    /// Retângulo (em coordenadas de tela) que a pílula ocupa agora.
    private func pillRect() -> NSRect {
        let s = NotchLayout(Preferences.shared.settings).size(store.mode, notch: notch, sessions: store.ordered, attachments: !store.pastedImages.isEmpty, extras: NotchTabs.extras(music: music, pending: store.pending.count, modules: modules, shell: shell, sessionsEmpty: store.sessions.isEmpty, sessions: store.ordered, usage: store.showsUsageFootnote), showAll: store.listShowsAll)
        let layout = NotchLayout(Preferences.shared.settings)
        return FloatingPlacement.pillRect(screen: screen.frame, size: s, notch: notch, mode: store.mode, closedWidth: notch.width + layout.wing * 2)
    }

    /// Tela cheia: a janela de aplicativo abre (ou vem para a frente) e fecha; a pílula continua no notch.
    private func applyFullscreen(_ on: Bool) {
        if on { appWindow.show() } else { appWindow.closeFromShell() }
    }

    /// true = o atalho foi tratado (e não segue para o terminal).
    private func perform(_ action: FullscreenAction, in window: NSWindow) -> Bool {
        switch action {
        case .none: return false
        case .goTo(let i): if shell.terminalList.indices.contains(i) { shell.showTerminal(shell.terminalList[i]) }
        case .closeCurrent: if let t = shell.terminal { shell.requestEnd(t) }
        case .cycle(let step): shell.cycleTerminal(step)
        case .newTerminal: shell.openSibling()
        case .nextNeedingYou: shell.showNextNeedingYou()
        case .openSwitcher: shell.switcherOpen = true
        case .toggleHistory: shell.toggleHistoryDrawer()
        case .cycleTab(let step):
            let all = NotchTabs.items(modules: modules, music: music).map(\.target)
            withAnimation(Anim.morph) { shell.cycleTab(step, among: all, music: music, sessionsEmpty: store.sessions.isEmpty) }
        case .closeHistory: shell.closeHistoryDrawer()
        case .closeSwitcher: shell.closeSwitcher()
        case .blurField: _ = window.makeFirstResponder(nil)
        case .toggleSidebar: withAnimation(.easeOut(duration: 0.15)) { shell.toggleSidebar() }
        case .toggleEditor: shell.toggleEditor()
        case .closeWindow: appWindow.window?.performClose(nil)
        case .listKey(let k): return shell.projectsKeyHandler?(k) ?? false
        case .openFind: shell.openFind()
        case .saveFile: shell.viewer.save()
        case .findInFile: FileEditorRegistry.showFind()
        case .closeViewer: if !FileEditorRegistry.hideFindIfVisible() { shell.closeViewer() }
        case .showChanges: shell.showChangesOfCurrentProject()
        case .openQuickOpen: shell.openQuickOpen()
        case .closeQuickOpen: shell.closeQuickOpen()
        case .closeFind: shell.closeFind()
        case .fontBigger: shell.changeFontSize(by: 1)
        case .fontSmaller: shell.changeFontSize(by: -1)
        case .fontReset: shell.resetFontSize()
        }
        return true
    }

    /// Clicar num agente: se ele roda num terminal do Filchr, abre o terminal (na pílula ou em tela cheia); senão abre a conversa
    /// (saindo antes da tela cheia, que não tem conversa). true = tratado aqui.
    private func interceptOpen(_ id: String) -> Bool {
        // Em tela cheia o clique num card escolhe a sessão na faixa: o detalhe mostra o terminal dela ou a conversa. Não sai da tela cheia.
        if shell.isFullscreen {
            if let s = store.sessions.first(where: { $0.id == id }), let t = shell.routeForOpening(s).terminal { shell.showTerminal(t) }
            shell.fullscreenSelection = .agent(id)
            return true
        }
        let decision = shell.routeForOpening(store.sessions.first { $0.id == id })
        switch decision.route {
        case .terminal:
            if let t = decision.terminal { shell.showTerminal(t); store.isExpanded = true }
            return true
        case .leaveFullscreenThenConversation, .conversation: return false
        }
    }

    /// "Abrir no terminal" de uma sessão: se é de um terminal nosso, mostra ele.
    private func focusEmbedded(_ s: AgentSession) -> Bool {
        guard let t = shell.routeForOpening(s).terminal else { return false }
        shell.showTerminal(t); store.isExpanded = true
        return true
    }

    private func refresh() {
        panel.alphaValue = (!hasNotch && store.mode == .hidden) ? 0 : 1
        if !store.isReachable { panel.ignoresMouseEvents = true; lastInside = false }
    }

    static let shrinkGrace: TimeInterval = 0.8
    private var ownedCursor: PointerKind?

    /// Passa a posição do mouse aos itens (para o destaque) e mantém a mãozinha sobre o que se clica.
    private func updateHover(inside: Bool, mouse: NSPoint) {
        if AppWindowController.ownsMouse { return }          // o mouse está na janela de aplicativo: o hover e o cursor são dela
        let field = HoverField.shared
        field.update(mouse: inside ? HoverField.contentPoint(screenMouse: mouse, panelFrame: panel.frame) : nil)
        applyCursor(want: inside ? field.pointerKind : nil, source: "relógio")
    }

    /// Chamado a cada movimento do mouse sobre a pílula (pela view que a hospeda): ajusta o cursor no mesmo evento.
    private var pillCursorRectsPending = false
    /// As áreas clicáveis da pílula mudaram: o sistema refaz as áreas de cursor dela no próximo ciclo (várias mudanças viram uma).
    private func invalidatePillCursorRects() {
        guard !pillCursorRectsPending else { return }
        pillCursorRectsPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pillCursorRectsPending = false
                if let v = self.panel.contentView { self.panel.invalidateCursorRects(for: v) }
            }
        }
    }

    private func refreshCursor() {
        if AppWindowController.ownsMouse { return }          // o mouse está na janela de aplicativo: a pílula não mexe no hover (o registro mostrou o dono alternando 1 ↔ 0 a cada movimento)
        let field = HoverField.shared
        field.update(mouse: HoverField.contentPoint(screenMouse: NSEvent.mouseLocation, panelFrame: panel.frame))
        applyCursor(want: field.pointerKind, source: "movimento")
    }

    private func applyCursor(want: PointerKind?, source: String) {
        if NSApp.isActive { ownedCursor = nil; return }          // app ativo: o cursor vem das áreas de cursor do sistema; definir daqui brigava com ele e o cursor piscava
        if let cursor = PillCursor.next(want: want, owned: ownedCursor, shown: NSCursor.currentSystem ?? NSCursor.current) {
            cursor.set(); CursorProbe.shared?.set(source, cursor)
        }
        ownedCursor = want
    }

    private func pollMouse() {
        if menuTracking { return }          // enquanto o menu está aberto, a pílula fica como está
        let rect = pillRect()
        if rect != trackedRect { previousRect = trackedRect; trackedRect = rect; rectChangedAt = Date() }
        let mouse = NSEvent.mouseLocation
        // Se a pílula encolheu agora (troca de faixa, pedido resolvido…), o mouse pode ter ficado fora só por isso:
        // por um instante vale também o tamanho anterior, para ela não fechar por completo.
        let stillInOld = Date().timeIntervalSince(rectChangedAt) < Self.shrinkGrace && previousRect.insetBy(dx: -4, dy: -4).contains(mouse)
        let reallyInside = rect.insetBy(dx: -4, dy: -4).contains(mouse)
        if reallyInside { shell.holdOpenUntil = nil }
        // Depois de voltar ou fechar o terminal a pílula encolhe e o mouse (que estava no canto da larga) fica fora dela:
        // por alguns segundos ela espera o mouse voltar, em vez de recolher e parar de receber cliques.
        let held = (shell.holdOpenUntil ?? .distantPast) > Date()
        let inside = store.isReachable && (reallyInside || (lastInside && stillInOld) || (held && lastInside))
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }     // clique só é capturado sobre a pílula (só grava se mudou)
        updateHover(inside: inside, mouse: mouse)
        guard inside != lastInside else { return }
        lastInside = inside
        collapseTask?.cancel()
        if inside { if store.hoverExpands { store.isExpanded = true }; return }      // com o cartão de CI à vista o mouse só o alcança: os botões ficam clicáveis
        if store.isTyping { return }                // digitando: só recolhe quando o foco sair
        // pequeno atraso evita "piscar" ao mover o mouse na borda
        collapseTask = Task { try? await Task.sleep(for: .milliseconds(Int(Preferences.shared.settings.collapseDelayMs))); if !Task.isCancelled { store.collapse() } }
    }
}

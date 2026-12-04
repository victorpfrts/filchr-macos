import AppKit
import SwiftUI

/// O conteúdo da janela de Repos: o aviso em destaque (se veio de um) e, embaixo, Board, PRs e Pipelines (ADR 2026-11-19).
struct ReposWindowRoot: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var ci: CIStore
    @ObservedObject var alerts: CIAlertSource
    @ObservedObject private var prefs = Preferences.shared

    var body: some View {
        let s = prefs.settings
        ZStack {
            TranslucentBackground(color: Color(nsColor: TerminalTheme.color(shell.appearance.theme.background)), opacity: Appearance.clampOpacity(s.surfaceOpacity), blur: s.surfaceBlurAmount)
            ReposAppView(shell: shell, ci: ci, alerts: alerts).padding(.top, ReposWindowController.titleInset)
        }
        .environment(\.layout, NotchLayout(s)).environment(\.shell, shell)
        .environment(\.hoverHost, ReposWindowController.host)
        .hoverSpaceFillingWindow()
    }
}

/// A janela de Repos: uma segunda janela, leve, aberta pelo notch ("Board, PRs e Pipelines ↗", um aviso, o cartão da pílula fechada).
/// Não mexe no Dock nem no menu (o app continua "accessory"); fechar a janela solta o conteúdo, e o Azure volta ao ritmo lento.
@MainActor
final class ReposWindowController: NSObject, NSWindowDelegate {
    /// Hospedeiro do hover desta janela (1 é a janela de arquivos, 0 a pílula).
    static let host = 2
    /// A faixa da barra de título transparente: o conteúdo começa abaixo dela.
    static let titleInset: CGFloat = 14

    private let shell: ShellState
    private(set) var window: NSWindow?
    private var hoverTimer: Timer?
    private var keyMonitor: Any?
    private var cursorRectsPending = false
    /// Ativar o app: os testes trocam por uma função vazia.
    var activateApp: () -> Void = { NSApp.activate(ignoringOtherApps: true) }
    var frameAutosaveName: String? = "FilchrReposWindow"

    init(shell: ShellState) { self.shell = shell }

    var isOpen: Bool { window?.isVisible == true }

    /// Abre a janela, ou a traz para a frente. Sem Azure configurado (`shell.ci` vazio) não há o que mostrar: não abre.
    func show() {
        guard shell.ci != nil, shell.ciAlerts != nil else { return }
        if window == nil { window = makeWindow() }
        guard let w = window else { return }
        if w.contentView == nil { w.contentView = makeContent() }
        activateApp()
        w.makeKeyAndOrderFront(nil)
        startHover()
    }

    func close() { window?.close() }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Repos"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 640, height: 420)
        w.delegate = self
        if let name = frameAutosaveName {
            if !w.setFrameUsingName(name) { w.center() }
            w.setFrameAutosaveName(name)
        } else { w.center() }
        return w
    }

    private func makeContent() -> NSView {
        guard let ci = shell.ci, let alerts = shell.ciAlerts else { return NSView() }
        let v = HoverHostingView(rootView: ReposWindowRoot(shell: shell, ci: ci, alerts: alerts))
        v.host = Self.host
        return v
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        stopHover()
        shell.reposFocus = nil
        (notification.object as? NSWindow)?.contentView = nil          // fechada, larga o conteúdo: as áreas de hover saem junto
    }

    // MARK: hover, cursor e ⌘W

    private func startHover() {
        stopHover()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        HoverField.shared.framesObservers[Self.host] = { [weak self] in self?.invalidateCursorRects() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let w = self.window, e.window === w,
                  e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "w" else { return e }
            w.performClose(nil); return nil
        }
        invalidateCursorRects()
    }

    private func stopHover() {
        hoverTimer?.invalidate(); hoverTimer = nil
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        HoverField.shared.framesObservers[Self.host] = nil
        if AppWindowController.ownsMouse(host: Self.host) { AppWindowController.setOwnsMouse(false, host: Self.host); HoverField.shared.update(mouse: nil) }
    }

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

    /// Alimenta o hover com a posição do mouse na janela (a mesma maneira da janela de arquivos).
    private func tick() {
        guard let w = window, w.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let over = w.frame.contains(mouse) && NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0) == w.windowNumber
        AppWindowController.setOwnsMouse(over, host: Self.host)
        let field = HoverField.shared
        if over { field.update(mouse: HoverField.contentPoint(screenMouse: mouse, panelFrame: w.frame), host: Self.host) }
        else if field.mouse != nil, field.mouseHost == Self.host { field.update(mouse: nil) }
    }
}

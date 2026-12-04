import AppKit

/// SÓ PARA O TESTE (spike): uma janela com um terminal real, aberta com FILCHR_SPIKE_TERMINAL=<pasta> [FILCHR_SPIKE_CLAUDE=1].
/// Serve para conferir à mão foco, Cmd+V, cores e o Claude Code antes de levar o terminal para dentro do notch.
@MainActor
final class TerminalSpikeWindow: NSObject {
    static let shared = TerminalSpikeWindow()
    private var window: NSWindow?
    private var session: TerminalSession?

    func show(directory: String, claude: Bool) {
        let s = TerminalSession(kind: claude ? .claude : .shell, directory: directory, command: claude ? "exec claude" : nil)
        session = s
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 460), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Filchr · teste de terminal · \((directory as NSString).lastPathComponent)"
        w.contentView = s.view
        w.isReleasedWhenClosed = false
        w.center(); window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(s.view)
    }
}

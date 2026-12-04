import AppKit

/// ⌘Q: decide, pelo que está aberto e pela preferência, se sai direto, avisa do terminal local ou pergunta "manter ou encerrar" (ver `QuitPolicy`).
@MainActor
enum QuitFlow {
    static func reply(shell: ShellState?, sessions: [AgentSession], preference: QuitPreference) -> NSApplication.TerminateReply {
        let local = shell?.liveTerminalCount ?? 0, persistent = shell?.persistentTerminalCount ?? 0
        let busy = persistent > 0 && preference == .ask ? (shell?.busyPersistentTerminalCount(sessions: sessions) ?? 0) : 0
        switch QuitPolicy.plan(local: local, persistent: persistent, busyPersistent: busy, preference: preference) {
        case .quit(let endAll):
            if endAll { endEverything(shell) }
            return .terminateNow
        case .warnLocal(let endAll):
            guard let msg = QuitGuard.message(liveTerminals: local, persistent: persistent) else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = msg.title; alert.informativeText = msg.detail
            alert.addButton(withTitle: "Cancelar"); alert.addButton(withTitle: "Sair mesmo")
            alert.alertStyle = .warning
            guard run(alert) == .alertSecondButtonReturn else { return .terminateCancel }
            if endAll { endEverything(shell) }
            return .terminateNow
        case .askChoice(let n):
            let msg = QuitGuard.choiceMessage(busy: n)
            let alert = NSAlert()
            alert.messageText = msg.title; alert.informativeText = msg.detail
            alert.addButton(withTitle: "Sair e manter"); alert.addButton(withTitle: "Sair e encerrar tudo"); alert.addButton(withTitle: "Cancelar")
            alert.showsSuppressionButton = true; alert.suppressionButton?.title = "Lembrar minha escolha"
            let r = run(alert)
            let remember = alert.suppressionButton?.state == .on
            switch r {
            case .alertFirstButtonReturn:
                if remember { Preferences.shared.settings.quitWithTerminals = .keep }
                return .terminateNow
            case .alertSecondButtonReturn:
                if remember { Preferences.shared.settings.quitWithTerminals = .end }
                endEverything(shell)
                return .terminateNow
            default: return .terminateCancel
            }
        }
    }

    /// Encerra de vez: os terminais do app (a lista de reabrir fica vazia) e tudo o que o ptyd ainda guarda, inclusive os de segundo plano.
    private static func endEverything(_ shell: ShellState?) {
        shell?.endAll()
        TerminalSession.ptyClient().shutdown(force: true)
    }

    private static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        // Acima da pílula, senão o aviso abre escondido atrás dela e o app parece travado. O runModal devolve a janela ao nível de
        // diálogo ao começar, então o nível é aplicado de novo já com o laço modal rodando.
        DispatchQueue.main.async { alert.window.level = FolderPicker.level; alert.window.orderFrontRegardless() }
        return alert.runModal()      // runModal-ok: o app está saindo, não há pílula nem música para travar
    }
}

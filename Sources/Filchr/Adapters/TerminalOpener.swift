import AppKit

/// Leva você ao terminal onde a sessão roda. Do mais preciso ao mais genérico:
/// 1. aba exata (hoje: Orca, pelo handle que o hook registrou);
/// 2. o app do terminal (bundle id herdado do ambiente do Claude, funciona com qualquer terminal);
/// 3. sem informação: qualquer terminal conhecido aberto, ou o Terminal.app na pasta da sessão.
enum TerminalOpener {
    static let orcaCLI = "/Applications/Orca.app/Contents/Resources/bin/orca"
    static let candidates = [
        "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "com.apple.Terminal",
    ]

    /// Se a sessão roda num terminal do próprio Filchr, mostra esse terminal em vez de procurar uma janela de fora. O app liga isto ao iniciar.
    @MainActor static var embeddedFocus: ((AgentSession) -> Bool)?

    @MainActor static func focus(_ s: AgentSession) {
        if embeddedFocus?(s) == true { return }
        if isSafeToken(s.orcaHandle), FileManager.default.isExecutableFile(atPath: orcaCLI) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: orcaCLI)
            p.arguments = ["terminal", "switch", "--terminal", s.orcaHandle]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil { activate(bundleID: s.termApp.isEmpty ? "com.stablyai.orca" : s.termApp); return }
        }
        if !s.termApp.isEmpty, activate(bundleID: s.termApp) { return }
        open(cwd: s.cwd)
    }

    @MainActor @discardableResult
    static func activate(bundleID: String) -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }
        app.activate(options: [.activateAllWindows])
        return true
    }

    @MainActor static func open(cwd: String) {
        let preferred = Legacy.env("TERMINAL")
        for id in (preferred.map { [$0] } ?? []) + candidates where activate(bundleID: id) { return }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        let url = URL(fileURLWithPath: cwd.isEmpty ? NSHomeDirectory() : cwd)
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    /// O handle vira argumento de um processo: só aceita caracteres seguros.
    static func isSafeToken(_ s: String) -> Bool {
        !s.isEmpty && s.count < 100 && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }
}

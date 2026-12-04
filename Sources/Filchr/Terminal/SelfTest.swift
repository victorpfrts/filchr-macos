import AppKit

/// `Filchr selftest`: um teste de fumaça do app EMPACOTADO. Sobe um terminal de verdade (shell de login, pseudo-terminal, emulador), roda um
/// comando, confere a saída e termina com código 0 (ok) ou 1. Serve para o `.app` ser conferido sozinho, sem janela e sem depender do
/// diretório de build (o `swift test` roda no build; este roda no que será usado de verdade).
@MainActor
enum SelfTest {
    static func run() -> Never {
        _ = NSApplication.shared
        let marker = "FILCHR-SELFTEST-\(Int.random(in: 1000...9999))"
        let session = TerminalSession(kind: .shell, directory: NSHomeDirectory(), command: "echo \(marker); exit 7")
        let end = Date().addingTimeInterval(15)
        while Date() < end, !(session.screenText.contains(marker) && session.exitCode != nil) { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        let sawOutput = session.screenText.contains(marker)
        let code = session.exitCode
        print("terminal: saída \(sawOutput ? "ok" : "AUSENTE"), código de saída \(code.map(String.init) ?? "nenhum") (esperado 7)")
        // O emulador também precisa aceitar um tema (paleta de 16 cores) sem falhar.
        session.apply(TerminalAppearance(theme: .tokyo))
        print("tema: ok")
        let ok = sawOutput && code == 7
        print(ok ? "selftest: OK" : "selftest: FALHOU")
        exit(ok ? 0 : 1)
    }
}

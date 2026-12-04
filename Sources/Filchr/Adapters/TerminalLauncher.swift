import AppKit

/// O que abrir no terminal: só o shell na pasta, o `claude` puro (sem aviso de canal; a sessão aparece no notch pelos hooks),
/// ou o Claude pelo `Filchr claude` (com o canal, para o campo de texto do notch funcionar; o Claude mostra um aviso a cada abertura).
enum LaunchMode: Equatable {
    case shell
    case claude(binary: String)
    case claudePlain
    /// O Claude já com a primeira mensagem (uma nota, por exemplo). `binary` = com o canal do Filchr; nil = `claude` puro.
    case claudePrompt(binary: String?, prompt: String)
}

/// Texto do pequeno script `.command` que o terminal executa. Nada aqui roda nada: só monta texto, então os casos difíceis
/// (nomes de pasta com espaço, aspas, `$`, crase, quebra de linha) são testados de verdade, executando o script.
enum LaunchScript {
    /// Entre aspas simples, que não interpretam nada; uma aspa simples dentro vira `'\''`.
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func make(path: String, title: String, mode: LaunchMode, shellFlags: String = "-l -i") -> String {
        var lines = [
            "#!/bin/zsh",
            "# Gerado pelo Filchr para abrir este projeto. Pode apagar.",
            // O app pode ter sido aberto de dentro do Orca ou do Claude Code: sem isto, o terminal novo herda as variáveis dessa
            // outra sessão (o Claude se acharia uma sessão-filha e não gravaria a conversa; o notch enviaria texto para a aba errada).
            // O shell de login relê seu .zshrc depois, então a configuração do próprio usuário volta.
            "for v in $(env | cut -d= -f1 | grep -E '^(ORCA_|CLAUDE_CODE_|CLAUDE_PID$|CLAUDE_EFFORT$|CLAUDECODE$)'); do unset \"$v\"; done",
            "printf '\\033]0;%s\\007' \(quote(title))",
            "cd -- \(quote(path)) 2>/dev/null || { printf 'A pasta não existe mais: %s\\n' \(quote(path)); exec \"$SHELL\" -l; }",
        ]
        switch mode {
        case .shell:
            lines.append("exec \"$SHELL\" -l")
        case .claudePlain:
            // O shell de login interativo acha o `claude` pelo PATH do seu terminal; se não achar, avisa e deixa o shell aberto.
            let inner = "command -v claude >/dev/null 2>&1 || { printf 'Não encontrei o comando claude no PATH\\n'; exec \"$SHELL\" -l; }; exec claude"
            lines.append("exec \"$SHELL\" \(shellFlags) -c \(quote(inner))")
        case .claude(let binary):
            lines.append("[ -x \(quote(binary)) ] || { printf 'Não achei o Filchr em %s\\n' \(quote(binary)); exec \"$SHELL\" -l; }")
            // Um shell de login interativo carrega o PATH do seu terminal (onde o `claude` está), como numa aba comum.
            lines.append("exec \"$SHELL\" \(shellFlags) -c \(quote("exec \(quote(binary)) claude"))")
        case .claudePrompt(let binary, let prompt):
            // O texto passa por duas camadas de aspas (a do script e a do `-c`); `quote` trata aspas, `$`, crase e quebras de linha nas duas.
            if let binary {
                lines.append("[ -x \(quote(binary)) ] || { printf 'Não achei o Filchr em %s\\n' \(quote(binary)); exec \"$SHELL\" -l; }")
                lines.append("exec \"$SHELL\" \(shellFlags) -c \(quote("exec \(quote(binary)) claude \(quote(prompt))"))")
            } else {
                let inner = "command -v claude >/dev/null 2>&1 || { printf 'Não encontrei o comando claude no PATH\\n'; exec \"$SHELL\" -l; }; exec claude \(quote(prompt))"
                lines.append("exec \"$SHELL\" \(shellFlags) -c \(quote(inner))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

enum LaunchError: Error, Equatable {
    case terminalNotInstalled
    case cannotWriteScript
    case openFailed
}

/// Terminais que abrem um arquivo `.command` rodando-o numa janela nova.
struct TerminalApp: Equatable, Identifiable {
    let name: String
    let bundleID: String
    var id: String { bundleID }
    static let terminal = TerminalApp(name: "Terminal", bundleID: "com.apple.Terminal")
    static let iTerm = TerminalApp(name: "iTerm2", bundleID: "com.googlecode.iterm2")
    static let known = [terminal, iTerm]

    @MainActor static func installed() -> [TerminalApp] {
        known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }
}

/// Porta: abre um terminal numa pasta. Hoje há um adaptador (arquivo `.command`); outros entram sem mexer no resto.
@MainActor
protocol TerminalLauncher {
    func launch(path: String, mode: LaunchMode) async -> Result<Void, LaunchError>
}

/// Grava um script em `~/.filchr/launch` e o entrega ao terminal escolhido (`open -a`). Não usa AppleScript, então não pede
/// nenhuma permissão do macOS. Cada chamada abre uma janela nova.
@MainActor
final class CommandFileLauncher: TerminalLauncher {
    typealias Opener = (_ file: URL, _ terminalBundleID: String) async -> Bool

    private let terminal: () -> String
    private let directory: URL
    private let opener: Opener
    private let now: () -> Date
    static let keepScripts: TimeInterval = 600          // scripts antigos saem a cada lançamento; o terminal já os leu há muito

    init(terminal: @escaping () -> String, directory: URL = HookCommand.dir.appendingPathComponent("launch"),
         now: @escaping () -> Date = { Date() }, opener: @escaping Opener = CommandFileLauncher.openWithWorkspace) {
        self.terminal = terminal; self.directory = directory; self.opener = opener; self.now = now
    }

    func launch(path: String, mode: LaunchMode) async -> Result<Void, LaunchError> {
        let name = (path as NSString).lastPathComponent
        let title: String
        switch mode { case .shell: title = name; case .claude, .claudePlain, .claudePrompt: title = "\(name) · claude" }
        let script = LaunchScript.make(path: path, title: title, mode: mode)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            sweepOldScripts()
            let safe = String(name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" })
            let file = directory.appendingPathComponent("\(safe)-\(UUID().uuidString.prefix(8)).command")
            try script.write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            return await opener(file, terminal()) ? .success(()) : .failure(.openFailed)
        } catch { return .failure(.cannotWriteScript) }
    }

    private func sweepOldScripts() {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where f.pathExtension == "command" {
            if let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, now().timeIntervalSince(d) > Self.keepScripts {
                try? fm.removeItem(at: f)
            }
        }
    }

    nonisolated static func openWithWorkspace(_ file: URL, _ bundleID: String) async -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        do { _ = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()); return true }
        catch { return false }
    }
}

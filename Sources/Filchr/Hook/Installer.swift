import Foundation

/// `Filchr install [--settings-path <arquivo>]` / `uninstall`
/// Mescla os hooks e o statusline no settings.json do Claude Code, sem apagar nada do que já existe.
/// Sempre faz backup antes. O statusline original é encadeado (`--chain`) e guardado para desinstalar.
enum Installer {
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "StopFailure", "SessionEnd"]
    /// Reconhece os comandos que instalamos, inclusive os do nome antigo (AgentNotch), para migrar sem duplicar.
    static let markers = ["Filchr", "AgentNotch"]
    static func isOurCommand(_ cmd: String?) -> Bool { cmd.map { c in markers.contains { c.contains($0) } } ?? false }

    static func run(install: Bool, args: [String]) -> Never {
        let path = args.firstIndex(of: "--settings-path").map { args[$0 + 1] }
            ?? NSHomeDirectory() + "/.claude/settings.json"
        let real = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        // Desinstalar não cria link; instalar grava o caminho estável (o link aponta para o binário que rodou o install).
        let bin = install ? StableBinary.ensureLink(to: real) : real
        do {
            let url = URL(fileURLWithPath: path)
            var settings = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]) ?? [:]
            let backup = path + ".filchr-backup-\(Int(Date().timeIntervalSince1970 * 1000))"
            if FileManager.default.fileExists(atPath: path) { try FileManager.default.copyItem(atPath: path, toPath: backup); print("backup: \(backup)") }
            try FileManager.default.createDirectory(at: HookCommand.dir, withIntermediateDirectories: true)
            let origFile = HookCommand.dir.appendingPathComponent("statusline.orig.json")

            var hooks = settings["hooks"] as? [String: Any] ?? [:]
            for e in events {   // remove entradas nossas (idempotente) e, se instalando, adiciona de novo
                var groups = (hooks[e] as? [[String: Any]] ?? []).filter { !isOurs($0) }
                if install {
                    var h: [String: Any] = ["type": "command", "command": "\(quote(bin)) hook"]
                    if e == "PermissionRequest" { h["timeout"] = 45 }
                    groups.append(["hooks": [h]])
                }
                hooks[e] = groups.isEmpty ? nil : groups
            }
            settings["hooks"] = hooks.isEmpty ? nil : hooks

            let current = settings["statusLine"] as? [String: Any]
            let currentCmd = current?["command"] as? String
            if install {
                if let currentCmd, isOurCommand(currentCmd) {
                    // Já instalado (talvez pelo nome antigo): aponta para este executável e mantém o --chain.
                    let tail = currentCmd.range(of: " statusline").map { String(currentCmd[$0.lowerBound...]) } ?? " statusline"
                    settings["statusLine"] = ["type": "command", "command": "\(quote(bin))\(tail)"]
                } else if let currentCmd {
                    try JSONSerialization.data(withJSONObject: current!).write(to: origFile)
                    settings["statusLine"] = ["type": "command", "command": "\(quote(bin)) statusline --chain \(quote(currentCmd))"]
                } else if current == nil {
                    try? FileManager.default.removeItem(at: origFile)
                    settings["statusLine"] = ["type": "command", "command": "\(quote(bin)) statusline"]
                }
            } else if isOurCommand(currentCmd) {
                if let d = try? Data(contentsOf: origFile), let orig = try? JSONSerialization.jsonObject(with: d) { settings["statusLine"] = orig }
                else { settings["statusLine"] = nil }
            }

            let out = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: url)
            print(install ? "instalado em \(path)" : "removido de \(path)")
            if install {
                print("Para responder pelo notch em qualquer terminal, abra o Claude por: \(quote(bin)) claude")
                print("(sugestão de atalho: alias cn=\(quote(quote(bin) + " claude")))")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("erro: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func isOurs(_ group: [String: Any]) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains { isOurCommand($0["command"] as? String) }
    }

    private static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

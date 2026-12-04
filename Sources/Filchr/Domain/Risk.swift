import Foundation

/// Classifica pedidos perigosos. Estes NÃO são aprovados pelo ícone da mini: o ✓ abre a lista
/// com o comando inteiro, para você ler antes de confirmar.
enum Risk {
    private static let commandPatterns = [
        #"\brm\s+(-[a-zA-Z]*[rRf][a-zA-Z]*|--recursive|--force)"#,
        #"\bgit\s+push\b.*(--force|-f\b|--force-with-lease)"#,
        #"\bgit\s+(reset\s+--hard|clean\s+-[a-zA-Z]*f|checkout\s+--\s|branch\s+-D)"#,
        #"\bsudo\b"#,
        #"(curl|wget)\b.*\|\s*(sudo\s+)?(ba|z)?sh"#,
        #"\b(chmod|chown)\s+-R"#,
        #"\bdd\s+if="#, #"\bmkfs"#, #">\s*/dev/"#,
        #"\b(npm|yarn|pnpm)\s+publish"#, #"\bdocker\s+(system\s+prune|rm\s+-f)"#,
        #"(?i)\b(drop\s+(table|database)|truncate\s+table)"#,
    ]
    private static let sensitivePaths = [".env", ".ssh/", "id_rsa", "credentials", ".aws/", ".npmrc", "settings.json", "secrets"]
    private static let fileTools: Set<String> = ["Write", "Edit", "MultiEdit", "NotebookEdit"]

    static func isRisky(toolName: String, command: String) -> Bool {
        if toolName == "Bash" {
            return commandPatterns.contains { command.range(of: $0, options: .regularExpression) != nil }
        }
        if fileTools.contains(toolName) {
            let c = command.lowercased()
            return sensitivePaths.contains { c.contains($0) }
        }
        return false
    }

    /// Qualquer comando que cite um caminho sensível (`cat ~/.ssh/id_rsa`): não é "perigoso" para a mini, mas nenhuma regra automática o libera.
    static func mentionsSensitivePath(_ text: String) -> Bool {
        let t = text.lowercased()
        return sensitivePaths.contains { t.contains($0) }
    }

    static func isRisky(_ s: AgentSession) -> Bool { isRisky(toolName: s.toolName, command: s.command) }
}

import Foundation

/// Qual agente roda a sessão, para o nome curto e o glifo neutro (a cor é só dos estados).
enum AgentKind: Equatable {
    case claude, codex, gemini
    case other(String)

    init(tool: String) {
        let t = tool.lowercased()
        if t.contains("claude") { self = .claude }
        else if t.contains("codex") { self = .codex }
        else if t.contains("gemini") { self = .gemini }
        else { self = .other(tool) }
    }

    var shortName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .other(let n): return n
        }
    }
}

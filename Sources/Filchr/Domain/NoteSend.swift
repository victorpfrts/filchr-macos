import Foundation

/// Se uma sessão pode receber uma nota agora, e o texto que vai para ela.
enum SendAvailability: Equatable {
    case ready
    case unavailable(String)      // o motivo, mostrado no menu em vez de a sessão sumir

    var isReady: Bool { self == .ready }
}

enum NoteSend {
    /// `route` vem do `MessageRouter` (canal MCP, teclas ao terminal ou nenhum). Fica separado para o cálculo ser testável.
    /// O canal MCP entrega na fila do Claude, então vale mesmo com um pedido de permissão aberto; por teclas, com o diálogo
    /// aberto elas o responderiam, por isso a sessão aparece desligada.
    static func availability(for s: AgentSession, route: MessageRoute?) -> SendAvailability {
        switch route {
        case .channel?: return .ready
        case .embedded?, .orca?: return s.canTypeNow ? .ready : .unavailable("aguardando aprovação")
        case nil:
            switch AgentKind(tool: s.tool) {
            case .claude: return .unavailable("aberta sem o canal")
            case .codex, .gemini, .other: return .unavailable("só leitura")
            }
        }
    }

    /// A nota vira o argumento de `claude "…"` ao abrir uma conversa nova; acima disto o sistema pode recusar o comando.
    static let maxFirstMessage = 20_000
    static func fitsAsFirstMessage(_ text: String) -> Bool { text.count <= maxFirstMessage }

    /// As pastas que o menu "Nova conversa em…" pode usar: as que existem, e as de dentro de cada grupo. A pasta-mãe de um grupo também
    /// vale (as de dentro só são lidas quando a aba Projetos abre, então sem isso o menu ficava vazio até alguém abri-la).
    static func folders(in projects: [Project]) -> [Project] {
        projects.flatMap { $0.isGroup ? [$0] + $0.children : [$0] }.filter(\.exists)
    }

    /// O que chega ao Claude: avisa de onde vem e entrega o texto inteiro.
    static func message(for note: Note) -> String {
        "Nota do Filchr:\n\n" + note.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import Foundation

/// Por onde uma mensagem digitada no notch chega ao Claude. Do mais universal ao mais restrito:
/// 1. canal MCP do Claude Code: funciona em qualquer terminal, em sessões iniciadas com o canal;
/// 2. terminal do próprio Filchr: o app é dono do terminal e escreve nele (sem canal, sem aviso);
/// 3. teclas enviadas à aba do terminal: hoje só o Orca;
/// 4. nenhum: o campo de texto fica desligado (só leitura).
enum MessageRoute { case channel, embedded, orca }

/// Tudo aqui roda na thread principal: achar o terminal do Filchr mexe no estado da casca (que é da thread principal).
/// Sem isto, `send` (uma função assíncrona) continuava numa thread de fundo depois do primeiro `await` e derrubava o app ao consultar o terminal.
@MainActor
enum MessageRouter {
    /// Quem acha o terminal do Filchr onde uma sessão roda. O app liga isto ao iniciar; fora dele (testes), não há terminais.
    static var embeddedLookup: (AgentSession) -> TerminalSession? = { _ in nil }

    static func route(for s: AgentSession) -> MessageRoute? {
        if ChannelSender.isAvailable(s) { return .channel }
        if embeddedLookup(s) != nil { return .embedded }
        return TerminalSender.canSend(s) ? .orca : nil
    }

    /// Pelo canal, a mensagem vai para a fila do Claude: não há diálogo para "responder por engano".
    /// Por teclas, com um pedido de permissão aberto elas iriam para o diálogo, então fica desligado.
    static func canTypeNow(_ s: AgentSession) -> Bool {
        switch route(for: s) {
        case .channel?: return true
        case .embedded?, .orca?: return s.canTypeNow       // por teclas, com um pedido de permissão aberto elas responderiam o diálogo
        case nil: return false
        }
    }

    static func send(_ raw: String, to s: AgentSession) async -> Result<Void, TerminalSender.Failure> {
        switch route(for: s) {
        case .channel?: return await ChannelSender.send(raw, to: s)
        case .embedded?:
            guard let t = embeddedLookup(s) else { return .failure(.unavailable) }
            return await EmbeddedSender.send(raw, to: t)
        case .orca?: return await TerminalSender.send(raw, to: s)
        case nil: return .failure(.unavailable)
        }
    }

    /// Interromper a resposta (tecla Esc): só por teclas, então não vale para o canal.
    static func interrupt(_ s: AgentSession) async -> Result<Void, TerminalSender.Failure> {
        switch route(for: s) {
        case .embedded?: return embeddedLookup(s).map { EmbeddedSender.interrupt($0) } ?? .failure(.unavailable)
        case .orca?: return await TerminalSender.interrupt(s)
        default: return .failure(.unavailable)
        }
    }
}

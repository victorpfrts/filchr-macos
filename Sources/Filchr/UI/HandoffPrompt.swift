import SwiftUI

/// A pergunta (ou o andamento) de "Continuar no Filchr", mostrada DENTRO do card e da faixa, sem janela modal: uma janela modal trava a pílula, a música e
/// os avisos (há um teste que proíbe `runModal`). É o mesmo jeito do "encerrar terminal" (✓ e ↩ no lugar dos ícones).
enum HandoffPrompt: Equatable {
    case confirmMove          // sessão parada: encerrar o Claude de fora e abrir aqui?
    case confirmInterrupt     // trabalhando: interromper e continuar?
    case confirmForce         // não saiu em 5 s: forçar?
    case working              // encerrando e abrindo
    case notice(String)       // algo deu errado; OK dispensa
    case moved(String)        // acabou de passar para o Filchr: uma linha por alguns segundos no card novo (não bloqueia nada)

    var needsAnswer: Bool { switch self { case .confirmMove, .confirmInterrupt, .confirmForce: return true; default: return false } }
    /// Ocupa o card (ícones e faixa); o aviso de "movida" só escreve a linha, sem trocar os controles.
    var occupiesCard: Bool { if case .moved = self { return false }; return true }
}

enum HandoffPromptText {
    /// A frase que ocupa o lugar do detalhe da linha (e o texto da faixa).
    static func text(_ p: HandoffPrompt, termApp: String, cwd: String) -> String {
        let where_ = TerminalMenuModel.terminalName(termApp).map { "do \($0)" } ?? "de fora"
        let folder = (cwd as NSString).lastPathComponent
        switch p {
        case .confirmMove: return "Encerrar o Claude \(where_) e continuar aqui\(folder.isEmpty ? "" : ", em \(folder)")?"
        case .confirmInterrupt: return "Ele está trabalhando. Interromper e continuar aqui?"
        case .confirmForce: return "O Claude não encerrou em 5 s. Forçar o encerramento?"
        case .working: return "Encerrando o Claude de fora e abrindo a conversa aqui…"
        case .notice(let m): return m
        case .moved(let m): return m.isEmpty ? "Conversa movida " + (TerminalMenuModel.terminalName(termApp).map { "do \($0)" } ?? "de fora") : m
        }
    }
    static func confirmLabel(_ p: HandoffPrompt) -> String {
        switch p { case .confirmMove: return "Confirmar: continuar no Filchr"; case .confirmInterrupt: return "Confirmar: interromper e continuar"
        case .confirmForce: return "Confirmar: forçar o encerramento"; case .notice: return "OK"; case .working: return "Aguarde"; case .moved: return "" }
    }
}

@MainActor
final class HandoffPromptState: ObservableObject {
    static let shared = HandoffPromptState()
    @Published private(set) var prompts: [String: HandoffPrompt] = [:]
    static let movedSeconds: Double = 4
    func prompt(for id: String) -> HandoffPrompt? { prompts[id] }
    /// A pergunta que ocupa o card (sem o aviso de "movida").
    func activePrompt(for id: String) -> HandoffPrompt? { prompts[id].flatMap { $0.occupiesCard ? $0 : nil } }
    func set(_ p: HandoffPrompt?, for id: String) { prompts[id] = p }
}

/// No lugar do ícone do terminal enquanto há uma pergunta: ✓ confirma, ↩ cancela; trabalhando, um indicador; aviso, só o OK.
struct HandoffPromptButtons: View {
    let session: AgentSession
    let prompt: HandoffPrompt
    var body: some View {
        switch prompt {
        case .working:
            ProgressView().controlSize(.small).frame(width: 28, height: 28).accessibilityLabel("Aguarde")
        case .notice:
            IconButton(symbol: "checkmark", tint: .white.opacity(0.7), label: "OK") { HandoffFlow.cancel(session) }
        case .moved:
            EmptyView()
        default:
            HStack(spacing: 2) {
                IconButton(symbol: "checkmark", tint: prompt == .confirmForce ? .bad : .claude, label: HandoffPromptText.confirmLabel(prompt)) { HandoffFlow.accept(session) }
                IconButton(symbol: "arrow.uturn.backward", tint: .white.opacity(0.7), label: "Cancelar") { HandoffFlow.cancel(session) }
            }
        }
    }
}

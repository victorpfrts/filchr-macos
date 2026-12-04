import Foundation

enum TerminalMenuAction: Equatable { case openTerminal, continueNow, continueWhenDone, cancelWait, interrupt, take }

struct TerminalMenuItem: Equatable {
    enum Role: Equatable { case normal, primary, danger }
    var action: TerminalMenuAction
    var title: String
    var enabled = true
    var role: Role = .normal
    var separatorBefore = false
}

/// O que o menu do ícone do terminal (e a faixa da conversa) oferece, por estado da sessão. Puro: a tela só desenha.
enum TerminalMenuModel {
    /// "Terminal", "iTerm", "Orca"…: onde a conversa roda, quando se sabe.
    static func terminalName(_ termApp: String) -> String? {
        ["com.apple.Terminal": "Terminal", "com.googlecode.iterm2": "iTerm", "com.stablyai.orca": "Orca", "com.microsoft.VSCode": "VS Code"][termApp]
    }

    /// A consequência dita no próprio item: a informação vem antes do clique, no lugar de uma pergunta depois.
    static func consequence(_ termApp: String) -> String { terminalName(termApp).map { "fecha o Claude no \($0)" } ?? "fecha o Claude de lá" }

    static func openTitle(_ termApp: String) -> String { terminalName(termApp).map { "Abrir no \($0)" } ?? "Abrir no terminal de origem" }

    /// nil = sem menu: o ícone segue como sempre (abre o terminal). É o caso de sessão que já está no Filchr ou que não dá para mover.
    static func items(plan: HandoffPlan, inFilchrTerminal: Bool, inPtyd: Bool, waiting: Bool, termApp: String) -> [TerminalMenuItem]? {
        if inFilchrTerminal { return nil }
        let open = TerminalMenuItem(action: .openTerminal, title: openTitle(termApp))
        if inPtyd { return [open, .init(action: .take, title: "Assumir no Filchr", role: .primary)] }
        switch plan {
        case .ready:
            return [open, .init(action: .continueNow, title: "Continuar no Filchr (\(consequence(termApp)))", role: .primary)]
        case .waitForTurn:
            let wait: TerminalMenuItem = waiting
                ? .init(action: .cancelWait, title: "Cancelar \u{201C}continuar no Filchr quando terminar\u{201D}")
                : .init(action: .continueWhenDone, title: "Continuar no Filchr quando terminar", role: .primary)
            return [open, wait, .init(action: .interrupt, title: "Interromper e continuar no Filchr…", role: .danger, separatorBefore: true)]
        case .blockedByApproval:
            return [open, .init(action: .continueNow, title: "Continuar no Filchr (responda ao pedido primeiro)", enabled: false, role: .primary)]
        case .unavailable:
            return nil
        }
    }

    struct Banner: Equatable { var text: String; var button: String; var action: TerminalMenuAction; var enabled = true }

    /// A faixa curta da tela da conversa. nil = não mostra (já é do Filchr, ou não dá para mover).
    static func banner(plan: HandoffPlan, inFilchrTerminal: Bool, inPtyd: Bool, waiting: Bool, termApp: String) -> Banner? {
        if inFilchrTerminal { return nil }
        let runs = terminalName(termApp).map { "Esta conversa roda no \($0), fora do Filchr." } ?? "Esta conversa roda fora do Filchr."
        if inPtyd { return .init(text: "Esta conversa foi aberta com Filchr claude em outro terminal.", button: "Assumir no Filchr", action: .take) }
        switch plan {
        case .ready: return .init(text: runs, button: "Continuar no Filchr", action: .continueNow)
        case .waitForTurn:
            return waiting ? .init(text: "Vai continuar no Filchr quando o turno terminar.", button: "Cancelar", action: .cancelWait)
                           : .init(text: runs, button: "Continuar quando terminar", action: .continueWhenDone)
        case .blockedByApproval: return .init(text: "Responda ao pedido de permissão para poder continuar no Filchr.", button: "Continuar no Filchr", action: .continueNow, enabled: false)
        case .unavailable: return nil
        }
    }
}

/// Faixas dispensadas (por conversa), só enquanto o app roda.
@MainActor
final class HandoffBannerState: ObservableObject {
    static let shared = HandoffBannerState()
    @Published private(set) var dismissed: Set<String> = []
    func dismiss(_ id: String) { dismissed.insert(id) }
    func isDismissed(_ id: String) -> Bool { dismissed.contains(id) }
}

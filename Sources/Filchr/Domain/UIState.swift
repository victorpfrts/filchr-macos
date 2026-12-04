import Foundation

/// Os quatro estados visuais do app. Só eles usam cor, e cada um tem uma forma própria, então continuam
/// distintos em tons de cinza (desenho v2, tela 1). Informação que não é estado (reunião, nota, música) fica neutra.
enum UIState: String, CaseIterable, Equatable {
    case needsYou, working, done, error

    var label: String {
        switch self {
        case .needsYou: return "Precisa de você"
        case .working: return "Trabalhando"
        case .done: return "Concluído"
        case .error: return "Erro"
        }
    }

    var shape: StateShape {
        switch self {
        case .needsYou: return .exclamationCircle
        case .working: return .spinnerArc
        case .done: return .checkCircle
        case .error: return .crossSquare
        }
    }
}

enum StateShape: String, Equatable {
    case exclamationCircle, spinnerArc, checkCircle, crossSquare
}

extension AgentStatus {
    var uiState: UIState {
        switch self {
        case .working: return .working
        case .waitingApproval: return .needsYou
        case .done: return .done
        case .error: return .error
        }
    }
}

extension AgentSession {
    var uiState: UIState { status.uiState }
}

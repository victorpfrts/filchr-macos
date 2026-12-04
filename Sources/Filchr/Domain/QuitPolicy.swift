import Foundation

/// O que fazer ao sair com terminais persistentes ocupados. Fica em Ajustes; "Lembrar minha escolha" no aviso grava aqui.
enum QuitPreference: String, Codable, CaseIterable, Equatable {
    case ask, keep, end
    var title: String { switch self { case .ask: return "Perguntar"; case .keep: return "Manter os terminais"; case .end: return "Encerrar os terminais" } }
}

/// O que o ⌘Q faz, dado o que está aberto. Puro: quem executa (o aviso, o encerramento) fica na casca.
enum QuitPlan: Equatable {
    /// Sai direto. `endAll`: antes, encerra os terminais persistentes (preferência "Encerrar").
    case quit(endAll: Bool)
    /// Há terminal local, que morre ao sair: o aviso de sempre (que também diz que os persistentes continuam).
    case warnLocal(endAll: Bool)
    /// Persistentes com trabalho em andamento e preferência "Perguntar": três botões.
    case askChoice(busy: Int)
}

enum QuitPolicy {
    /// - local: terminais sem persistência (morrem ao sair). persistent: terminais vivos no ptyd. busyPersistent: os que têm comando rodando ou o Claude trabalhando.
    static func plan(local: Int, persistent: Int, busyPersistent: Int, preference: QuitPreference) -> QuitPlan {
        if local > 0 { return .warnLocal(endAll: preference == .end && persistent > 0) }
        guard persistent > 0 else { return .quit(endAll: false) }
        switch preference {
        case .keep: return .quit(endAll: false)
        case .end: return .quit(endAll: true)
        case .ask: return busyPersistent > 0 ? .askChoice(busy: busyPersistent) : .quit(endAll: false)       // parados: nada a perder, eles voltam sozinhos
        }
    }
}

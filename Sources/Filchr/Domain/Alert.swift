import Foundation

/// Tipo de um alerta, para a ordem de prioridade configurável. (Não confundir com `AlertKind`, que escolhe o som.)
enum AlertType: String, CaseIterable, Equatable, Codable {
    case approval, error, meeting, done, music, usage

    var title: String {
        switch self {
        case .approval: return "Pedidos de aprovação"
        case .error: return "Erro de CI ou de agente"
        case .meeting: return "Reunião em menos de 15 min"
        case .done: return "Concluído e ainda não visto"
        case .music: return "Música"
        case .usage: return "Uso do limite"
        }
    }
}

/// O que cabe na asa da pílula fechada (56 pt): um glifo e até três caracteres.
struct WingSummary: Equatable {
    static let maxText = 3
    var glyph: String
    var text: String
    init(glyph: String, text: String = "") {
        self.glyph = glyph
        self.text = String(text.prefix(Self.maxText))
    }
}

/// Uma ação do cartão. O papel decide o desenho: `confirm` (verde, aceitar), `dismiss` (vermelho, recusar), `neutral`.
struct AlertAction: Equatable, Identifiable {
    enum Role: Equatable { case confirm, dismiss, neutral }
    var id: String
    var title: String
    var symbol: String? = nil      // ícone SF Symbols; sem ele, o cartão desenha um botão de texto
    var role: Role = .neutral
}

/// Posição numa fila de pedidos ("1 de 2").
struct AlertQueue: Equatable {
    var position: Int
    var total: Int
    var label: String { "\(position) de \(total)" }
}

/// O dado único do qual a pílula fechada, o cartão de alerta e a lista são três visões (ver o ADR da arquitetura modular).
struct Alert: Identifiable, Equatable {
    var id: String
    var module: ModuleID
    var type: AlertType
    var state: UIState?            // nil = informativo, desenhado em neutro
    var source: String?            // agente ou provedor ("Claude Code", "Azure DevOps"...)
    var title: String
    var caption: String = ""       // linha pequena do cartão ("projeto · ferramenta"); vazia = usa o título
    var detail: String = ""
    var queue: AlertQueue?
    var actions: [AlertAction] = []  // da esquerda para a direita; a última é a principal
    var ref: String? = nil          // referência opaca do módulo (ex.: id da sessão), devolvida ao executar uma ação
    var wing: WingSummary
    var since: Date
    var expiresAt: Date?
    /// Sobe na fila sem virar "erro": hoje, o limite de uso a partir de 85% (passa logo depois dos pedidos de aprovação).
    var urgent = false

    func isActive(at now: Date) -> Bool { expiresAt.map { $0 > now } ?? true }

    /// Espera algo de você (tem estado) ou é uma reunião chegando. Informação de fundo (música, uso do limite normal) não conta
    /// como "mais um alerta" no "+N" da asa: senão ele apareceria o tempo todo.
    var isNoteworthy: Bool { state != nil || type == .meeting }
}

/// Ordem em que os tipos disputam a asa direita. Aprovação é sempre a primeira, mesmo que a lista pedida a mova ou a omita;
/// tipos que faltam entram no fim, na ordem padrão.
struct AlertPriority: Equatable {
    /// A tabela única de prioridade (ADR 2026-11-16, decisão 10): pedido > compromisso perto > concluída não vista > erro (CI ou agente) > música > limite.
    /// O limite urgente (≥ 85%) sobe para logo depois do pedido. Vale para a asa da pílula fechada; a aba ao abrir segue a mesma ordem (`OpeningTab`).
    static let standardOrder: [AlertType] = [.approval, .meeting, .done, .error, .music, .usage]
    static let standard = AlertPriority()

    private(set) var order: [AlertType]

    init(_ requested: [AlertType] = AlertPriority.standardOrder) {
        var seen = Set<AlertType>(), out: [AlertType] = []
        for t in [AlertType.approval] + requested + Self.standardOrder where seen.insert(t).inserted { out.append(t) }
        order = out
    }

    func rank(_ t: AlertType) -> Int { order.firstIndex(of: t) ?? order.count }
    /// O lugar de um alerta na fila: o do tipo, menos o limite urgente, que fica entre o pedido e o resto.
    func rank(_ a: Alert) -> Double { a.type == .usage && a.urgent ? Double(rank(.approval)) + 0.5 : Double(rank(a.type)) }
}

struct AlertSelection: Equatable {
    var primary: Alert?
    var others: [Alert]
    /// O "+N" da asa: quantos alertas que importam ficaram de fora. A lista completa continua em `others`.
    var overflow: Int { others.filter(\.isNoteworthy).count }
}

enum AlertArbiter {
    /// Escolhe o alerta da asa. Vencidos saem; ganha o tipo de maior prioridade. Entre pedidos de aprovação vale a fila
    /// (o mais antigo primeiro); entre os demais do mesmo tipo, o mais novo.
    static func select(_ alerts: [Alert], priority: AlertPriority = .standard, now: Date = .now) -> AlertSelection {
        let sorted = alerts.filter { $0.isActive(at: now) }.sorted { a, b in
            let (ra, rb) = (priority.rank(a), priority.rank(b))
            if ra != rb { return ra < rb }
            if a.since != b.since { return a.type == .approval ? a.since < b.since : a.since > b.since }
            return a.id < b.id
        }
        return AlertSelection(primary: sorted.first, others: Array(sorted.dropFirst()))
    }
}

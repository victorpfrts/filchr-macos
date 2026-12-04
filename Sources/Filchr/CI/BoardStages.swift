import Foundation

/// A categoria de um estado no Azure (a mesma em todos os processos, mesmo que os nomes mudem).
enum StateCategory: Int, Comparable {
    case proposed, inProgress, resolved, completed, removed, unknown

    init(azure: String) {
        switch azure {
        case "Proposed": self = .proposed
        case "InProgress": self = .inProgress
        case "Resolved": self = .resolved
        case "Completed": self = .completed
        case "Removed": self = .removed
        default: self = .unknown
        }
    }

    static func < (a: StateCategory, b: StateCategory) -> Bool { a.rawValue < b.rawValue }
}

/// Um estado de um tipo de item como o Azure o descreve.
struct WorkflowState: Equatable {
    let name: String
    let category: StateCategory
}

/// Uma etapa do board: o estado e os itens que estão nele. `isOther` marca o grupo dos estados que a descoberta não conhecia.
struct StageGroup: Equatable {
    let title: String
    let isOther: Bool
    var items: [WorkItemSummary]
}

/// Quão parado está um item na etapa.
enum StaleLevel: Equatable { case none, stale, critical }

/// As etapas do board: a ordem vem do que o Azure diz sobre cada tipo de item (cada tipo tem o seu fluxo), com ajuste manual por cima.
/// Tudo puro: a descoberta (rede) e a tela ficam de fora.
enum BoardStages {
    /// A linha do fluxo. Parte do tipo com mais estados (o fluxo longo, cuja ordem da API é a do processo); os estados que só outros tipos têm
    /// entram depois; no fim, ordena por categoria (Proposed → InProgress → Resolved → Completed → Removed), mantendo a ordem de chegada dentro dela.
    /// `manual` (do usuário) vai na frente, na ordem dada. Nomes são comparados sem diferenciar maiúsculas.
    static func order(types: [[WorkflowState]], manual: [String] = []) -> [String] {
        var seen = Set<String>(), merged: [WorkflowState] = []
        for list in types.enumerated().sorted(by: { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }).map(\.element) {
            for s in list where seen.insert(s.name.lowercased()).inserted { merged.append(s) }
        }
        let byCategory = merged.enumerated().sorted { ($0.element.category, $0.offset) < ($1.element.category, $1.offset) }.map(\.element.name)
        var out: [String] = [], placed = Set<String>()
        for name in manual + byCategory where placed.insert(name.lowercased()).inserted { out.append(name) }
        return out
    }

    /// Agrupa os itens por estado na ordem da linha do fluxo. Etapa sem item não aparece. Estado fora da linha vai para "Outros", no fim.
    /// Dentro da etapa: os meus primeiro, depois os parados há mais tempo.
    static func groups(_ items: [WorkItemSummary], order: [String], otherTitle: String = "Outros") -> [StageGroup] {
        let rank = Dictionary(order.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        func sorted(_ list: [WorkItemSummary]) -> [WorkItemSummary] {
            list.sorted { a, b in
                if a.assignedToMe != b.assignedToMe { return a.assignedToMe }
                return a.stateChangedAt != b.stateChangedAt ? a.stateChangedAt < b.stateChangedAt : a.number < b.number
            }
        }
        var known: [Int: [WorkItemSummary]] = [:], other: [WorkItemSummary] = []
        for item in items {
            if let r = rank[item.state.lowercased()] { known[r, default: []].append(item) } else { other.append(item) }
        }
        var out = known.keys.sorted().map { r in StageGroup(title: order[r], isOther: false, items: sorted(known[r] ?? [])) }
        if !other.isEmpty { out.append(StageGroup(title: otherTitle, isOther: true, items: sorted(other))) }
        return out
    }

    /// Parado a partir de `staleDays`; crítico a partir de `criticalDays` (que nunca fica abaixo do primeiro).
    static func staleLevel(days: Int, staleDays: Int, criticalDays: Int) -> StaleLevel {
        let critical = max(criticalDays, staleDays)
        return days >= critical ? .critical : (days >= staleDays ? .stale : .none)
    }
}

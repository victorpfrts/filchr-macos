import XCTest
@testable import Filchr

/// As etapas reais da Acme (consulta de 2026-10-21): o fluxo longo de Bug/User Story, o curto de Task e os nomes próprios de outros tipos.
private enum Flow {
    static func s(_ name: String, _ cat: StateCategory) -> WorkflowState { WorkflowState(name: name, category: cat) }
    static let long: [WorkflowState] = [
        s("New", .proposed), s("Aprovado", .inProgress), s("Ref. Técnico", .inProgress), s("Pronto para desenvolver", .inProgress),
        s("Em desenvolvimento", .inProgress), s("Code Review", .inProgress), s("Homologação", .inProgress),
        s("Aguardando liberação para Deploy", .inProgress), s("Pronto para produção", .resolved), s("Done", .completed), s("Removed", .removed)]
    static let bug: [WorkflowState] = [long[0], s("Em análise", .inProgress)] + Array(long[1...])      // o Bug tem um estado a mais
    static let task: [WorkflowState] = [s("New", .proposed), s("In Progress", .inProgress), s("Done", .completed), s("Removed", .removed)]
    static let homolog: [WorkflowState] = [s("New", .proposed), s("Em andamento", .inProgress), s("Resolvido", .resolved), s("Invalidado", .resolved), s("Done", .completed)]

    static func item(_ n: Int, _ state: String, mine: Bool = false, daysAgo: Int = 0) -> WorkItemSummary {
        WorkItemSummary(id: "i\(n)", number: n, title: "Item \(n)", type: "Bug", state: state, project: "Acme", assignedTo: nil, assignedToMe: mine,
                        stateChangedAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(daysAgo) * 86_400), url: nil)
    }
}

final class BoardStagesTests: XCTestCase {
    func testOrderFollowsTheLongestFlowThenCategoryForTheOthers() {
        let order = BoardStages.order(types: [Flow.task, Flow.bug, Flow.long, Flow.homolog])
        // o fluxo longo (ou o do Bug, o maior) dá a ordem; "Em análise" só existe no Bug e fica onde ele a pôs
        XCTAssertEqual(Array(order.prefix(9)), ["New", "Em análise", "Aprovado", "Ref. Técnico", "Pronto para desenvolver", "Em desenvolvimento", "Code Review", "Homologação", "Aguardando liberação para Deploy"])
        // os de outros tipos entram no fim da própria categoria (o tipo com mais estados primeiro), e as categorias seguem Proposed → InProgress → Resolved → Completed → Removed
        XCTAssertEqual(Array(order[9...10]), ["Em andamento", "In Progress"])
        XCTAssertLessThan(order.firstIndex(of: "Aguardando liberação para Deploy")!, order.firstIndex(of: "In Progress")!)
        XCTAssertLessThan(order.firstIndex(of: "Em andamento")!, order.firstIndex(of: "Pronto para produção")!)
        XCTAssertEqual(Array(order.suffix(5)), ["Pronto para produção", "Resolvido", "Invalidado", "Done", "Removed"])
    }

    func testTheOrderDoesNotDependOnWhichProjectListedFirst() {
        let a = BoardStages.order(types: [Flow.long, Flow.task])
        let b = BoardStages.order(types: [Flow.task, Flow.long])
        XCTAssertEqual(a, b)
    }

    func testManualOrderGoesFirstAndIsCaseInsensitive() {
        let order = BoardStages.order(types: [Flow.long, Flow.task], manual: ["in progress", "Em desenvolvimento"])
        XCTAssertEqual(Array(order.prefix(3)), ["in progress", "Em desenvolvimento", "New"])
        XCTAssertEqual(order.filter { $0.lowercased() == "in progress" }.count, 1, "sem duplicar")
        XCTAssertEqual(order.filter { $0 == "Em desenvolvimento" }.count, 1)
    }

    func testNoDiscoveryMeansOnlyTheManualOrder() {
        XCTAssertEqual(BoardStages.order(types: [], manual: ["A", "B"]), ["A", "B"])
        XCTAssertEqual(BoardStages.order(types: []), [])
    }

    func testGroupsFollowTheFlowSkipEmptyStagesAndNeverDropUnknownStates() {
        let order = BoardStages.order(types: [Flow.long, Flow.task])
        let items = [Flow.item(1, "Code Review"), Flow.item(2, "Em desenvolvimento"), Flow.item(3, "Estado Novo Do Azure"), Flow.item(4, "code review")]
        let groups = BoardStages.groups(items, order: order)
        XCTAssertEqual(groups.map(\.title), ["Em desenvolvimento", "Code Review", "Outros"])
        XCTAssertEqual(groups[1].items.map(\.number).sorted(), [1, 4], "maiúsculas não separam a etapa")
        XCTAssertTrue(groups[2].isOther); XCTAssertEqual(groups[2].items.map(\.number), [3])
        XCTAssertEqual(groups.flatMap(\.items).count, items.count, "nada some")
    }

    func testWithoutAnyKnownOrderEverythingLandsInOthers() {
        let groups = BoardStages.groups([Flow.item(1, "A"), Flow.item(2, "B")], order: [])
        XCTAssertEqual(groups.count, 1); XCTAssertTrue(groups[0].isOther); XCTAssertEqual(groups[0].items.count, 2)
    }

    func testInsideAStageMineComeFirstThenTheOldest() {
        let items = [Flow.item(1, "Code Review", daysAgo: 1), Flow.item(2, "Code Review", daysAgo: 9), Flow.item(3, "Code Review", mine: true, daysAgo: 0), Flow.item(4, "Code Review", mine: true, daysAgo: 3)]
        let g = BoardStages.groups(items, order: ["Code Review"])
        XCTAssertEqual(g[0].items.map(\.number), [4, 3, 2, 1])
    }

    func testStaleLevelHasTwoThresholds() {
        XCTAssertEqual(BoardStages.staleLevel(days: 6, staleDays: 7, criticalDays: 21), .none)
        XCTAssertEqual(BoardStages.staleLevel(days: 7, staleDays: 7, criticalDays: 21), .stale)
        XCTAssertEqual(BoardStages.staleLevel(days: 20, staleDays: 7, criticalDays: 21), .stale)
        XCTAssertEqual(BoardStages.staleLevel(days: 21, staleDays: 7, criticalDays: 21), .critical)
    }

    func testACriticalLimitBelowTheStaleOneNeverInvertsTheScale() {
        XCTAssertEqual(BoardStages.staleLevel(days: 5, staleDays: 7, criticalDays: 3), .none)
        XCTAssertEqual(BoardStages.staleLevel(days: 7, staleDays: 7, criticalDays: 3), .critical, "o crítico sobe até o parado")
    }

    func testAzureCategoryNamesMapAndUnknownOnesAreKept() {
        XCTAssertEqual(StateCategory(azure: "InProgress"), .inProgress)
        XCTAssertEqual(StateCategory(azure: "Resolved"), .resolved)
        XCTAssertEqual(StateCategory(azure: "Qualquer"), .unknown)
    }
}

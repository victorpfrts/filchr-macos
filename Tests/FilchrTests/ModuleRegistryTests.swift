import XCTest
@testable import Filchr

@MainActor
final class ModuleRegistryTests: XCTestCase {
    private final class FakeSource: AlertSource { var alerts: [Alert] = [] }

    private func alert(_ id: String, _ module: ModuleID, _ type: AlertType) -> Alert {
        Alert(id: id, module: module, type: type, state: nil, title: id, wing: WingSummary(glyph: "x"), since: Date(timeIntervalSince1970: 0))
    }
    private func make(_ defaults: UserDefaults? = nil) -> ModuleRegistry { ModuleRegistry(defaults: defaults ?? ScratchDefaults.make("reg")) }
    private let agents = ModuleInfo(id: .agents, title: "Agentes", symbol: "agents")
    private let music = ModuleInfo(id: .music, title: "Música", symbol: "music")
    private let ci = ModuleInfo(id: .ci, title: "CI", symbol: "ci", isPro: true, enabledByDefault: false)

    func testRegisterKeepsOrderAndReplacesTheSameModule() {
        let r = make()
        r.register(agents); r.register(music)
        r.register(ModuleInfo(id: .agents, title: "Agentes (novo)", symbol: "agents"))
        XCTAssertEqual(r.entries.map(\.info.title), ["Agentes (novo)", "Música"])
    }

    func testModulesDisabledByDefaultStayOffUntilTurnedOn() {
        let r = make()
        r.register(agents); r.register(ci)
        XCTAssertTrue(r.isEnabled(.agents))
        XCTAssertFalse(r.isEnabled(.ci))
        r.setEnabled(.ci, true)
        XCTAssertTrue(r.isEnabled(.ci))
        XCTAssertFalse(r.isEnabled(.notes), "módulo não registrado nunca está ligado")
    }

    func testChoiceSurvivesANewRegistryOnTheSameDefaults() {
        let d = ScratchDefaults.make("persist")
        let a = make(d); a.register(agents); a.register(ci)
        a.setEnabled(.ci, true); a.setEnabled(.agents, false)
        let b = make(d); b.register(agents); b.register(ci)
        XCTAssertFalse(b.isEnabled(.agents))
        XCTAssertTrue(b.isEnabled(.ci))
    }

    func testTabsFollowTheEnabledModules() {
        let r = make()
        r.register(agents)
        XCTAssertEqual(r.tabs.map(\.title), ["Agentes"])
        r.register(music)
        XCTAssertEqual(r.tabs.map(\.title), ["Agentes", "Música"])
        r.setEnabled(.music, false)
        XCTAssertEqual(r.tabs.map(\.title), ["Agentes"])
    }

    func testAlertsComeOnlyFromEnabledModulesAndGoThroughTheArbiter() {
        let r = make(), a = FakeSource(), m = FakeSource()
        a.alerts = [alert("ap", .agents, .approval)]
        m.alerts = [alert("mu", .music, .music)]
        r.register(agents, source: a); r.register(music, source: m)
        XCTAssertEqual(r.selection().primary?.id, "ap")
        XCTAssertEqual(r.selection().others.count, 1)
        r.setEnabled(.agents, false)
        XCTAssertEqual(r.selection().primary?.id, "mu", "módulo desligado não disputa a asa")
    }

    func testAlertsAreReadLiveFromTheSource() {
        let r = make(), a = FakeSource()
        r.register(agents, source: a)
        XCTAssertNil(r.selection().primary)
        a.alerts = [alert("novo", .agents, .done)]
        XCTAssertEqual(r.selection().primary?.id, "novo")
    }
}

@MainActor
final class ModuleTabsMappingTests: XCTestCase {
    func testExternalSwitchIsTheSingleSourceOfTruth() {
        var on = false
        let r = ModuleRegistry(defaults: ScratchDefaults.make("ext"))
        r.register(ModuleInfo(id: .music, title: "Música", symbol: "music", enabledByDefault: false), external: ExternalSwitch(get: { on }, set: { on = $0 }))
        XCTAssertFalse(r.isEnabled(.music))
        r.setEnabled(.music, true)
        XCTAssertTrue(on, "grava no interruptor de origem")
        XCTAssertTrue(r.isEnabled(.music))
        on = false
        XCTAssertFalse(r.isEnabled(.music), "e lê dele: se mudar lá, vale aqui")
    }

    func testTabsMapToTheirTargets() {
        XCTAssertEqual(ModuleTab.module(ModuleInfo(id: .agents, title: "Agentes", symbol: "a")).target, .view(.claude))
        XCTAssertEqual(ModuleTab.module(ModuleInfo(id: .music, title: "Música", symbol: "m")).target, .view(.spotify))
        XCTAssertEqual(ModuleTab.module(ModuleInfo(id: .notes, title: "Notas", symbol: "n")).target, .notes)
        XCTAssertNil(ModuleTab.module(ModuleInfo(id: .calendar, title: "Agenda", symbol: "c")).target, "módulo sem tela própria ainda")
    }

    func testRegistryTabsReachTheTabBarInOrderAgentesMusica() {
        let r = ModuleRegistry(defaults: ScratchDefaults.make("tabs"))
        r.register(ModuleInfo(id: .agents, title: "Agentes", symbol: "a"))
        r.register(ModuleInfo(id: .music, title: "Música", symbol: "m"))
        XCTAssertEqual(r.tabs.compactMap { t in t.target.map { _ in t.title } }, ["Agentes", "Música"])
        XCTAssertEqual(ViewMode.defaultTabs.map(\.title), ["Agentes", "Música"], "o padrão sem registro é o mesmo")
    }
}

@MainActor
final class TabAttentionTests: XCTestCase {
    private final class Source: AlertSource { var alerts: [Alert] = [] }
    private func alert(_ module: ModuleID, _ state: UIState?) -> Alert {
        Alert(id: UUID().uuidString, module: module, type: .approval, state: state, title: "t", wing: WingSummary(glyph: "x"), since: .now)
    }
    private let agents = ModuleInfo(id: .agents, title: "Agentes", symbol: "a")
    private let music = ModuleInfo(id: .music, title: "Música", symbol: "m")

    func testTabsSignalOnlyWhatNeedsYouOrFailed() {
        let r = ModuleRegistry(defaults: ScratchDefaults.make("att")), a = Source(), m = Source()
        r.register(agents, source: a); r.register(music, source: m)
        XCTAssertNil(r.attention(for: .module(agents)))
        a.alerts = [alert(.agents, nil), alert(.agents, .done), alert(.agents, .working)]
        XCTAssertNil(r.attention(for: .module(agents)), "informativo, concluído e trabalhando não pedem nada")
        a.alerts.append(alert(.agents, .error))
        XCTAssertEqual(r.attention(for: .module(agents)), .error)
        a.alerts.append(alert(.agents, .needsYou))
        XCTAssertEqual(r.attention(for: .module(agents)), .needsYou, "precisa de você vence erro")
        XCTAssertNil(r.attention(for: .module(music)), "cada aba só olha o seu módulo")
    }

    func testDisabledModulesDoNotSignal() {
        let r = ModuleRegistry(defaults: ScratchDefaults.make("att2")), a = Source()
        a.alerts = [alert(.agents, .needsYou)]
        r.register(agents, source: a)
        r.setEnabled(.agents, false)
        XCTAssertNil(r.attention(for: .module(agents)))
    }
}

@MainActor
final class ModuleOrderTests: XCTestCase {
    private func registry(_ d: UserDefaults) -> ModuleRegistry {
        let r = ModuleRegistry(defaults: d)
        for (id, title) in [(ModuleID.agents, "Agentes"), (.notes, "Notas"), (.projects, "Projetos")] { r.register(ModuleInfo(id: id, title: title, symbol: "x")) }
        return r
    }

    func testDefaultOrderIsRegistrationOrder() {
        XCTAssertEqual(registry(ScratchDefaults.make("mo1")).orderedEntries.map(\.info.id.rawValue), ["agents", "notes", "projects"])
    }

    func testMovingChangesTheTabsAndIsRemembered() {
        let d = ScratchDefaults.make("mo2")
        let r = registry(d)
        r.move(.projects, by: -1)
        XCTAssertEqual(r.tabs.map(\.id), ["agents", "projects", "notes"])
        XCTAssertEqual(registry(d).orderedEntries.map(\.info.id.rawValue), ["agents", "projects", "notes"], "a ordem sobrevive a reabrir o app")
    }

    func testMovingPastTheEdgesDoesNothing() {
        let r = registry(ScratchDefaults.make("mo3"))
        r.move(.agents, by: -1); r.move(.projects, by: 1)
        XCTAssertEqual(r.orderedEntries.map(\.info.id.rawValue), ["agents", "notes", "projects"])
    }

    func testDisabledTabsDisappearAndKeepTheirPlace() {
        let r = registry(ScratchDefaults.make("mo4"))
        r.move(.projects, by: -1); r.setEnabled(.notes, false)
        XCTAssertEqual(r.tabs.map(\.id), ["agents", "projects"])
        r.setEnabled(.notes, true)
        XCTAssertEqual(r.tabs.map(\.id), ["agents", "projects", "notes"])
    }

    func testAModuleRegisteredLaterGoesAfterTheOrderedOnes() {
        let d = ScratchDefaults.make("mo5")
        let r = registry(d); r.move(.projects, by: -1); r.move(.projects, by: -1)
        r.register(ModuleInfo(id: .calendar, title: "Calendário", symbol: "x"))
        XCTAssertEqual(r.orderedEntries.map(\.info.id.rawValue), ["projects", "agents", "notes", "calendar"])
    }
}

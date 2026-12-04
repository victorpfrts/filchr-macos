import XCTest
@testable import Filchr

@MainActor
final class AlertSourcesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)

    private func session(_ id: String, _ st: AgentStatus, asked: TimeInterval? = nil, manual: Bool = false, command: String = "npm test") -> AgentSession {
        AgentSession(id: id, project: "proj-\(id)", status: st, toolName: "Bash", command: command, message: "feito", manual: manual,
                     startedAt: t0, askedAt: asked.map { t0.addingTimeInterval($0) }, updatedAt: t0)
    }
    private func store(_ sessions: [AgentSession], usage: UsageInfo? = nil) -> SessionStore {
        let s = SessionStore(provider: FakeProvider())
        for x in sessions {
            // "não vista" é decidida pelo store na passagem de trabalhando para concluída, não vem do evento
            if x.status == .done && x.unseen { var w = x; w.status = .working; w.unseen = false; s.apply(.upsert(w)) }
            s.apply(.upsert(x))
        }
        if let usage { s.apply(.usage(usage)) }
        return s
    }
    private func approvals(_ alerts: [Alert]) -> [Alert] { alerts.filter { $0.type == .approval } }

    func testApprovalsBecomeAQueueOldestFirst() {
        // o store marca o instante em que cada pedido entra na fila: quem chega primeiro é o 1 de N
        let src = AgentsAlertSource(store: store([session("a", .waitingApproval), session("b", .waitingApproval)]))
        let a = approvals(src.alerts)
        XCTAssertEqual(a.map(\.title), ["proj-a", "proj-b"])
        XCTAssertEqual(a.map { $0.queue?.label }, ["1 de 2", "2 de 2"])
        XCTAssertEqual(a.first?.wing.text, "2")
        XCTAssertEqual(a.first?.state, .needsYou)
        XCTAssertEqual(a.first?.source, "Claude Code")
    }

    func testActionsFollowTheExistingRules() {
        func ids(_ s: AgentSession) -> [String] { AgentsAlertSource.actions(for: s).map(\.id) }
        XCTAssertEqual(ids(session("x", .waitingApproval, manual: true)), ["terminal"])
        XCTAssertEqual(ids(session("x", .waitingApproval, command: "rm -rf .build")), ["deny", "expand"], "arriscado: não aprova sem ler o comando")
        XCTAssertEqual(ids(session("x", .waitingApproval)), ["deny", "approve"])
        let normal = AgentsAlertSource.actions(for: session("x", .waitingApproval))
        XCTAssertEqual(normal.map(\.role), [.dismiss, .confirm], "a última é a principal")
    }

    func testApprovalCarriesTheSessionRefAndCaption() {
        let a = approvals(AgentsAlertSource(store: store([session("a", .waitingApproval)])).alerts)
        XCTAssertEqual(a.first?.ref, "a")
        XCTAssertEqual(a.first?.caption, "proj-a · Bash")
        let risky = approvals(AgentsAlertSource(store: store([session("r", .waitingApproval, command: "rm -rf x")])).alerts)
        XCTAssertTrue(risky.first?.caption.contains("perigoso") == true)
    }

    func testErrorAndUnseenDoneAndSingleApprovalWingText() {
        var done = session("d", .done); done.unseen = true
        let src = AgentsAlertSource(store: store([session("e", .error), done, session("p", .waitingApproval, asked: 1)]))
        let byType = Dictionary(grouping: src.alerts, by: \.type)
        XCTAssertEqual(byType[.error]?.first?.state, .error)
        XCTAssertEqual(byType[.done]?.first?.title, "proj-d")
        XCTAssertEqual(byType[.approval]?.first?.wing.text, "", "um pedido só: sem número na asa")
    }

    func testSeveralUnseenDoneCollapseIntoOneAlert() {
        var a = session("a", .done); a.unseen = true
        var b = session("b", .done); b.unseen = true
        let done = AgentsAlertSource(store: store([a, b])).alerts.filter { $0.type == .done }
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done.first?.title, "2 concluídas")
        XCTAssertEqual(done.first?.wing.text, "2")
    }

    func testUsageNeverIsAnErrorAlertTheLimitHasItsOwnLine() {
        let low = AgentsAlertSource(store: store([], usage: UsageInfo(fiveHour: 0.62))).alerts.first { $0.type == .usage }
        XCTAssertNil(low?.state, "62% é uso normal: sem cor de estado")
        XCTAssertEqual(low?.wing.text, "62%")
        let high = AgentsAlertSource(store: store([], usage: UsageInfo(fiveHour: 0.9))).alerts.first { $0.type == .usage }
        XCTAssertNil(high?.state, "o aviso do limite é a linha de progresso da pílula (UsageLimit), não um alerta de erro")
        XCTAssertNil(AgentsAlertSource(store: store([])).alerts.first { $0.type == .usage }, "sem dado de uso, sem alerta")
    }

    func testRegistryPutsAnApprovalAheadOfMusicAndUsage() {
        let s = store([session("p", .waitingApproval, asked: 1)], usage: UsageInfo(fiveHour: 0.5))
        let r = ModuleRegistry(defaults: ScratchDefaults.make("src"))
        r.register(ModuleInfo(id: .agents, title: "Agentes", symbol: "agents"), source: AgentsAlertSource(store: s))
        let sel = r.selection()
        XCTAssertEqual(sel.primary?.type, .approval)
        XCTAssertEqual(sel.others.count, 1, "o uso do limite fica na lista")
        XCTAssertEqual(sel.overflow, 0, "mas uso normal não conta no +N")
    }
}

@MainActor
final class MusicAlertSourceTests: XCTestCase {
    private struct Player: MusicProvider {
        var now: NowPlaying?
        func snapshot() -> NowPlaying? { now }
        func playPause() {}; func next() {}; func previous() {}
        func setVolume(_ percent: Int) {}; func setShuffling(_ on: Bool) {}; func setRepeating(_ on: Bool) {}; func seek(to seconds: TimeInterval) {}
    }
    private func now(_ state: PlaybackState) -> NowPlaying {
        NowPlaying(track: Track(id: "1", title: "Teardrop", artist: "Massive Attack", album: "Mezzanine", duration: 330, artworkURL: nil),
                   state: state, position: 10, volume: 50, shuffling: false, repeating: false)
    }

    func testOnlyAPlayingTrackProducesAnInformativeAlert() {
        let playing = MusicStore(provider: Player(now: now(.playing)), defaults: ScratchDefaults.make("m1"), loadImage: { _ in nil })
        playing.viewMode = .spotify; playing.refresh()      // a visão escolhida mostra música
        let a = MusicAlertSource(music: playing).alerts
        XCTAssertEqual(a.count, 1)
        XCTAssertNil(a.first?.state, "música é informativa: neutra")
        XCTAssertEqual(a.first?.title, "Teardrop")
        XCTAssertEqual(a.first?.module, .music)

        let hidden = MusicStore(provider: Player(now: now(.playing)), defaults: ScratchDefaults.make("m0"), loadImage: { _ in nil })
        hidden.refresh()      // visão "Agentes": a barra da música ocupa a asa mesmo assim (em qualquer aba, enquanto toca)
        XCTAssertEqual(MusicAlertSource(music: hidden).alerts.count, 1)

        let paused = MusicStore(provider: Player(now: now(.paused)), defaults: ScratchDefaults.make("m2"), loadImage: { _ in nil })
        paused.refresh()
        XCTAssertTrue(MusicAlertSource(music: paused).alerts.isEmpty)

        let none = MusicStore(provider: Player(now: nil), defaults: ScratchDefaults.make("m3"), loadImage: { _ in nil })
        none.refresh()
        XCTAssertTrue(MusicAlertSource(music: none).alerts.isEmpty)
    }
}

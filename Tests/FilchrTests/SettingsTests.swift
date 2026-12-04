import XCTest
@testable import Filchr

final class LayoutSettingsTests: XCTestCase {
    func testLimitLineIsOnByDefaultAndTheChoiceIsRemembered() throws {
        XCTAssertTrue(LayoutSettings().showLimitLine)
        XCTAssertTrue(try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500}"#.data(using: .utf8)!).showLimitLine, "arquivo antigo: ligada")
        var s = LayoutSettings(); s.showLimitLine = false
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).showLimitLine)
    }

    func testDefaultsKeepTheDesignApprovedByTheUser() {
        let s = LayoutSettings()
        XCTAssertEqual(s.listWidth, 460); XCTAssertEqual(s.conversationWidth, 560); XCTAssertEqual(s.conversationHeight, 238)
        XCTAssertEqual(s.maxRows, 5); XCTAssertEqual(s.wing, 56); XCTAssertEqual(s.closedExtraHeight, 0, "por padrão a pílula fechada tem a altura do notch"); XCTAssertEqual(s.collapseDelayMs, 120); XCTAssertTrue(s.soundOn)
    }

    func testClampsEveryValueToItsLimits() {
        var s = LayoutSettings(); s.listWidth = 10; s.conversationWidth = 9999; s.conversationHeight = -5; s.maxRows = 99; s.wing = 0; s.collapseDelayMs = 1e6
        let c = s.clamped()
        XCTAssertEqual(c.listWidth, LayoutSettings.listWidthRange.lowerBound); XCTAssertEqual(c.conversationWidth, LayoutSettings.conversationWidthRange.upperBound)
        XCTAssertEqual(c.conversationHeight, LayoutSettings.conversationHeightRange.lowerBound); XCTAssertEqual(c.maxRows, LayoutSettings.maxRowsRange.upperBound)
        XCTAssertEqual(c.wing, LayoutSettings.wingRange.lowerBound); XCTAssertEqual(c.collapseDelayMs, LayoutSettings.collapseDelayRange.upperBound)
    }

    func testClosedPillHeightGrowsBelowTheNotch() {
        let notch = NotchMetrics(width: 190, height: 32)
        var s = LayoutSettings(); s.closedExtraHeight = 12
        let l = NotchLayout(s), d = NotchLayout()
        XCTAssertEqual(d.size(.extended, notch: notch, sessions: []).height, 32)
        XCTAssertEqual(l.size(.extended, notch: notch, sessions: []).height, 44)
        XCTAssertEqual(l.size(.mini, notch: notch, sessions: []).height - d.size(.mini, notch: notch, sessions: []).height, 12)
        XCTAssertEqual(l.size(.hidden, notch: notch, sessions: []).height, 32, "escondida continua do tamanho do notch")
        XCTAssertEqual(l.size(.expanded, notch: notch, sessions: []).height, d.size(.expanded, notch: notch, sessions: []).height, "só os estados fechados mudam")
        s.closedExtraHeight = 999; XCTAssertEqual(NotchLayout(s).extraHeight, 20, "limite")
    }

    func testLayoutFollowsTheSettings() {
        let notch = NotchMetrics(width: 190, height: 32)
        let base = NotchLayout().size(.conversation, notch: notch, sessions: [])
        var s = LayoutSettings(); s.conversationWidth = 700; s.conversationHeight = 300; s.wing = 70
        let big = NotchLayout(s)
        XCTAssertEqual(big.size(.conversation, notch: notch, sessions: []).width, 700)
        XCTAssertEqual(big.size(.conversation, notch: notch, sessions: []).height - base.height, 62)
        XCTAssertEqual(big.size(.extended, notch: notch, sessions: []).width, 190 + 140)
    }

    /// A janela transparente tem tamanho fixo: nenhum ajuste permitido pode gerar uma pílula maior que ela.
    func testWindowAlwaysFitsEveryStateAtTheLargestSettings() {
        for notchH in [32.0, 38.0] {
            let notch = NotchMetrics(width: 200, height: notchH)
            let window = NotchLayout.windowSize(notch: notch)
            let many = (0..<12).map { AgentSession(id: "\($0)", project: "p", status: .waitingApproval, toolName: "Bash", command: "rm -rf x", startedAt: .now, updatedAt: .now) }
            for mode in [PillMode.hidden, .extended, .mini, .expanded, .conversation] {
                let s = NotchLayout(.maximum).size(mode, notch: notch, sessions: many)
                XCTAssertLessThanOrEqual(s.width, window.width, "\(mode)"); XCTAssertLessThanOrEqual(s.height, window.height, "\(mode)")
            }
        }
    }
}

@MainActor
final class PreferencesTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let d = ScratchDefaults.make("filchr.tests.\(UUID().uuidString)")
        return d
    }

    func testPersistsAcrossInstancesAndResets() {
        let d = freshDefaults()
        let a = Preferences(defaults: d)
        a.settings.listWidth = 500; a.settings.soundOn = false
        let b = Preferences(defaults: d)
        XCTAssertEqual(b.settings.listWidth, 500); XCTAssertFalse(b.settings.soundOn)
        b.reset(); XCTAssertEqual(Preferences(defaults: d).settings, LayoutSettings())
    }

    func testClampsWhileEditingAndSurvivesCorruptData() {
        let d = freshDefaults()
        let p = Preferences(defaults: d)
        p.settings.wing = 500; XCTAssertEqual(p.settings.wing, LayoutSettings.wingRange.upperBound)
        d.set(Data("lixo".utf8), forKey: "filchr.settings.v1")
        XCTAssertEqual(Preferences(defaults: d).settings, LayoutSettings(), "dados corrompidos: volta ao padrão")
    }

    func testPreviewShowsDemoAndRestoresEverything() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.usage(UsageInfo(fiveHour: 0.2)))
        var alerts = 0; s.onAlert = { _ in alerts += 1 }
        s.startPreview(.list)
        XCTAssertEqual(s.mode, .expanded); XCTAssertEqual(alerts, 0, "prévia não toca som")
        XCTAssertEqual(s.usage?.fiveHour, 0.62)
        s.collapse(); XCTAssertEqual(s.mode, .expanded, "fixada: não recolhe sozinha")
        s.startPreview(.conversation); XCTAssertEqual(s.mode, .conversation)
        s.startPreview(.extended); XCTAssertEqual(s.mode, .extended); XCTAssertTrue(s.pending.isEmpty)
        s.startPreview(.mini); XCTAssertEqual(s.mode, .mini)
        s.stopPreview()
        XCTAssertEqual(s.mode, .hidden); XCTAssertTrue(s.sessions.isEmpty); XCTAssertEqual(s.usage?.fiveHour, 0.2, "uso real de volta")
    }
}

@MainActor
final class PreviewCoordinatorTests: XCTestCase {
    func testEachControlOpensTheStateItAffects() {
        XCTAssertEqual(PreviewTarget.showing(.listWidth), .list); XCTAssertEqual(PreviewTarget.showing(.listRows), .list)
        XCTAssertEqual(PreviewTarget.showing(.conversationWidth), .conversation); XCTAssertEqual(PreviewTarget.showing(.conversationHeight), .conversation)
        XCTAssertEqual(PreviewTarget.showing(.wing), .extended); XCTAssertEqual(PreviewTarget.showing(.closedHeight), .extended)
    }

    func testOpensWhileAdjustingAndClosesAfterLinger() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.05)
        XCTAssertEqual(store.mode, .hidden)
        c.adjusting(.conversationHeight); XCTAssertEqual(store.mode, .conversation)
        c.adjusting(.wing); XCTAssertEqual(store.mode, .extended, "trocou de controle: troca de estado")
        c.finishedAdjusting()
        XCTAssertEqual(store.mode, .extended, "ainda mostra logo depois de soltar")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .hidden, "depois do tempo, fecha e limpa o exemplo")
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testTouchingAgainCancelsTheClose() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.1)
        c.adjusting(.listWidth); c.finishedAdjusting()
        try await Task.sleep(for: .milliseconds(50))
        c.adjusting(.listWidth)                        // voltou a mexer antes de fechar
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .expanded, "não fechou enquanto ele mexia")
        c.stop(); XCTAssertEqual(store.mode, .hidden)
    }

    func testPinnedPreviewIsRestoredAfterAdjusting() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.05)
        c.pin(.mini); XCTAssertEqual(store.mode, .mini)
        c.adjusting(.conversationWidth); XCTAssertEqual(store.mode, .conversation)
        c.finishedAdjusting(); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .mini, "volta ao exemplo fixado em vez de fechar")
        c.pin(nil); XCTAssertEqual(store.mode, .hidden)
    }

    func testRealSessionsAreUntouchedByThePreview() async throws {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "real", project: "meu-projeto", status: .working, startedAt: .now, updatedAt: .now)))
        let c = PreviewCoordinator(store: store, linger: 0.05)
        c.adjusting(.listWidth); c.finishedAdjusting(); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.sessions.map(\.id), ["real"]); XCTAssertEqual(store.mode, .extended)
    }
}

@MainActor
final class HoverPreviewTests: XCTestCase {
    func testHoveringAGroupShowsItsStateAndLeavingClosesIt() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.05, hoverLinger: 0.05)
        c.hover(.list); XCTAssertEqual(store.mode, .expanded)
        c.hover(.conversation); XCTAssertEqual(store.mode, .conversation, "passou para outro grupo")
        c.hover(.extended); XCTAssertEqual(store.mode, .extended)
        c.hover(nil)
        XCTAssertEqual(store.mode, .extended, "não pisca ao sair: espera um instante")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .hidden); XCTAssertTrue(store.sessions.isEmpty)
    }

    func testMovingBetweenRowsOfTheSameGroupDoesNotFlicker() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.05, hoverLinger: 0.1)
        c.hover(.list); c.hover(nil)                       // saiu de uma linha…
        try await Task.sleep(for: .milliseconds(40))
        c.hover(.list)                                     // …e entrou na seguinte
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .expanded, "continua aberta")
        c.stop()
    }

    func testReleasingASliderWhileStillHoveringKeepsThePreview() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.05, hoverLinger: 0.05)
        c.hover(.extended); c.adjusting(.wing); c.finishedAdjusting()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .extended, "mouse ainda sobre o grupo: não fecha depois de soltar")
        c.hover(nil); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .hidden)
    }

    func testPinnedPreviewComesBackAfterHover() async throws {
        let store = SessionStore(provider: FakeProvider())
        let c = PreviewCoordinator(store: store, linger: 0.05, hoverLinger: 0.05)
        c.pin(.mini)
        c.hover(.conversation); XCTAssertEqual(store.mode, .conversation)
        c.hover(nil); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.mode, .mini)
        c.pin(nil)
    }
}

@MainActor
final class ResetTests: XCTestCase {
    private func prefs() -> Preferences { Preferences(defaults: ScratchDefaults.make("filchr.tests.\(UUID().uuidString)")) }

    func testResettingOneGroupLeavesTheOthersAlone() {
        let p = prefs()
        p.settings.closedExtraHeight = 10; p.settings.wing = 70
        p.settings.listWidth = 600; p.settings.maxRows = 8
        p.settings.conversationWidth = 700; p.settings.conversationHeight = 400
        p.settings.soundOn = false; p.settings.collapseDelayMs = 400

        p.reset(.closed)
        XCTAssertEqual(p.settings.closedExtraHeight, 0); XCTAssertEqual(p.settings.wing, 56)
        XCTAssertEqual(p.settings.listWidth, 600, "lista intocada"); XCTAssertEqual(p.settings.conversationWidth, 700)
        p.reset(.list); XCTAssertEqual(p.settings.listWidth, 460); XCTAssertEqual(p.settings.maxRows, 5)
        XCTAssertEqual(p.settings.conversationHeight, 400, "conversa intocada")
        p.reset(.conversation); XCTAssertEqual(p.settings.conversationHeight, 238); XCTAssertEqual(p.settings.conversationWidth, 560)
        XCTAssertFalse(p.settings.soundOn, "comportamento intocado")
        p.reset(.behavior); XCTAssertTrue(p.settings.soundOn); XCTAssertEqual(p.settings.collapseDelayMs, 120)
        XCTAssertEqual(p.settings, LayoutSettings())
    }

    func testResetAllAndItPersists() {
        let d = ScratchDefaults.make("filchr.tests.\(UUID().uuidString)")
        let p = Preferences(defaults: d); p.settings.wing = 48; p.settings.closedExtraHeight = 2
        p.reset()
        XCTAssertEqual(Preferences(defaults: d).settings, LayoutSettings())
    }

    func testFreeDraggingKeepsTheLimits() {
        // A barra é contínua (sem degraus), mas os limites continuam valendo por trás.
        var s = LayoutSettings(); s.wing = 47.6
        XCTAssertEqual(s.clamped().wing, 47.6, "valor livre dentro do limite é mantido")
        s.wing = 1000; XCTAssertEqual(s.clamped().wing, LayoutSettings.wingRange.upperBound)
    }
}

final class ConversationWidthLinkTests: XCTestCase {
    private let notch = NotchMetrics(width: 190, height: 32)

    func testOffByDefaultAndKeepsItsOwnWidth() {
        XCTAssertFalse(LayoutSettings().conversationSameAsList)
        var s = LayoutSettings(); s.listWidth = 520; s.conversationWidth = 700
        XCTAssertEqual(NotchLayout(s).size(.conversation, notch: notch, sessions: []).width, 700)
    }

    func testWhenOnTheConversationFollowsTheList() {
        var s = LayoutSettings(); s.conversationSameAsList = true; s.conversationWidth = 700
        for w in [460.0, 520.0, 640.0] {
            s.listWidth = w
            XCTAssertEqual(NotchLayout(s).size(.conversation, notch: notch, sessions: []).width, w, "conversa = lista (\(w))")
            XCTAssertEqual(NotchLayout(s).size(.expanded, notch: notch, sessions: []).width, w)
        }
    }

    func testNeverNarrowerThanTheConversationMinimum() {
        var s = LayoutSettings(); s.conversationSameAsList = true; s.listWidth = 380
        XCTAssertEqual(NotchLayout(s).size(.conversation, notch: notch, sessions: []).width, 460, "abaixo disso o cabeçalho não cabe")
    }

    func testOlderSavedFileWithoutTheNewFieldKeepsTheUsersSettings() throws {
        let old = #"{"wing":48,"closedExtraHeight":2,"listWidth":500,"soundOn":false}"#   // sem conversationSameAsList e outros
        let s = try JSONDecoder().decode(LayoutSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.wing, 48); XCTAssertEqual(s.closedExtraHeight, 2); XCTAssertEqual(s.listWidth, 500); XCTAssertFalse(s.soundOn)
        XCTAssertFalse(s.conversationSameAsList); XCTAssertEqual(s.conversationWidth, 560, "campo ausente: padrão")
    }

    func testRoundTripAndWindowStillFits() throws {
        var s = LayoutSettings(); s.conversationSameAsList = true; s.listWidth = 600
        XCTAssertEqual(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)), s)
        var m = LayoutSettings.maximum; m.conversationSameAsList = true
        let window = NotchLayout.windowSize(notch: notch)
        XCTAssertLessThanOrEqual(NotchLayout(m).size(.conversation, notch: notch, sessions: []).width, window.width)
    }

    @MainActor func testResettingTheConversationGroupTurnsItOff() {
        let p = Preferences(defaults: ScratchDefaults.make("filchr.tests.\(UUID().uuidString)"))
        p.settings.conversationSameAsList = true; p.settings.listWidth = 600
        p.reset(.conversation)
        XCTAssertFalse(p.settings.conversationSameAsList); XCTAssertEqual(p.settings.listWidth, 600, "lista intocada")
    }
}

@MainActor
final class SessionLifetimeTests: XCTestCase {
    private func session(_ id: String, _ st: AgentStatus, pid: Int32, idle: TimeInterval) -> AgentSession {
        var s = AgentSession(id: id, project: "p", status: st, startedAt: .now.addingTimeInterval(-idle), updatedAt: .now.addingTimeInterval(-idle))
        s.pid = pid
        return s
    }

    func testIdleSessionStaysWhileTheClaudeProcessIsAlive() {
        let store = SessionStore(provider: FakeProvider())
        store.isProcessAlive = { $0 == 111 }
        store.apply(.upsert(session("a", .done, pid: 111, idle: 3 * 3600)))     // parada há 3 h, Claude ainda aberto
        store.prune()
        XCTAssertEqual(store.sessions.map(\.id), ["a"], "não some por tempo enquanto o processo vive")
        XCTAssertEqual(store.mode, .extended)
    }

    func testSessionLeavesWhenTheProcessDies() {
        let store = SessionStore(provider: FakeProvider())
        var alive: Set<Int32> = [1, 2]
        store.isProcessAlive = { alive.contains($0) }
        store.apply(.upsert(session("a", .working, pid: 1, idle: 0))); store.apply(.upsert(session("b", .done, pid: 2, idle: 0)))
        alive.remove(2); store.prune()
        XCTAssertEqual(store.sessions.map(\.id), ["a"])
        alive.remove(1); store.prune()
        XCTAssertTrue(store.sessions.isEmpty); XCTAssertEqual(store.mode, .hidden)
    }

    func testSessionsWithoutPidKeepTheOldTimeoutRule() {
        let store = SessionStore(provider: FakeProvider())
        store.isProcessAlive = { _ in true }
        store.apply(.upsert(session("old", .done, pid: 0, idle: 600)))
        store.apply(.upsert(session("fresh", .done, pid: 0, idle: 5)))
        store.prune()
        XCTAssertEqual(store.sessions.map(\.id), ["fresh"])
    }

    func testProbeDoesNotMistakeOtherProcessesForClaude() {
        XCTAssertFalse(ProcessProbe.isClaudeAlive(getpid()), "o processo de teste não é o Claude")
        XCTAssertFalse(ProcessProbe.isClaudeAlive(999_999)); XCTAssertFalse(ProcessProbe.isClaudeAlive(0))
    }

    func testEventCarriesThePid() {
        guard case .upsert(let s)? = FileEventProvider.parse(["id": "x", "project": "p", "status": "working", "pid": 4242]) else { return XCTFail() }
        XCTAssertEqual(s.pid, 4242)
    }

    func testAgoLabel() {
        XCTAssertEqual(SessionRow.ago(10), "agora"); XCTAssertEqual(SessionRow.ago(5 * 60), "há 5 min"); XCTAssertEqual(SessionRow.ago(3 * 3600), "há 3 h")
    }
}

@MainActor
final class BorderAlertTests: XCTestCase {
    private func session(_ id: String, _ st: AgentStatus) -> AgentSession {
        AgentSession(id: id, project: "p", status: st, toolName: "Bash", command: "ls", startedAt: .now, updatedAt: .now)
    }

    func testAttentionWhileAnApprovalIsPending() {
        let s = SessionStore(provider: FakeProvider())
        XCTAssertNil(s.borderAlert)
        s.apply(.upsert(session("1", .working))); XCTAssertNil(s.borderAlert, "trabalhando não pisca")
        s.apply(.upsert(session("1", .waitingApproval))); XCTAssertEqual(s.borderAlert, .attention)
        s.decide("1", approve: true); XCTAssertNil(s.borderAlert)
    }

    func testGreenBlinkAfterCompletionOnlyWhenClosed() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(session("1", .working))); s.apply(.upsert(session("1", .done)))
        XCTAssertEqual(s.borderAlert, .done, "concluiu: pisca verde")
        s.isExpanded = true; XCTAssertNil(s.borderAlert, "aberta você já está olhando")
        s.collapse(); XCTAssertEqual(s.borderAlert, .done)
    }

    func testAttentionWinsOverDone() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(session("a", .working))); s.apply(.upsert(session("a", .done)))
        s.apply(.upsert(session("b", .waitingApproval)))
        XCTAssertEqual(s.borderAlert, .attention)
    }
}

@MainActor
final class StaleUsageTests: XCTestCase {
    func testWindowThatAlreadyResetShowsZero() {
        let now = Date()
        let old = UsageInfo(fiveHour: 0.38, fiveHourResetsAt: now.addingTimeInterval(-3600))     // reiniciou há 1 h
        XCTAssertEqual(old.effectiveFiveHour(now: now), 0, "o 38% de 9 horas atrás não vale mais")
        XCTAssertNil(old.upcomingFiveHourReset(now: now), "sem reinício futuro conhecido")
        let live = UsageInfo(fiveHour: 0.38, fiveHourResetsAt: now.addingTimeInterval(3600))
        XCTAssertEqual(live.effectiveFiveHour(now: now), 0.38); XCTAssertNotNil(live.upcomingFiveHourReset(now: now))
        XCTAssertEqual(UsageInfo(fiveHour: 0.5).effectiveFiveHour(now: now), 0.5, "sem horário de reinício: mantém o valor")
    }

    func testStoreShowsZeroOnceTheClockPassesTheReset() throws {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.usage(UsageInfo(fiveHour: 0.38, fiveHourResetsAt: .now.addingTimeInterval(-60))))
        XCTAssertEqual(store.fiveHourNow, 0, "vencido desde a chegada")
        XCTAssertEqual(store.usage?.fiveHour, 0.38, "o valor recebido continua guardado; só a exibição muda")
    }
}

final class LastUsageRecoveryTests: XCTestCase {
    func testRecoversTheLastUsageLineAndIgnoresTheRest() throws {
        let log = """
        {"type":"usage","five":0.10,"fiveResets":1790000000}
        {"id":"x","status":"working"}
        {"type":"usage","five":0.38,"fiveResets":1790637000,"seven":0.75}
        {"id":"y","status":"done"}
        """
        let u = try XCTUnwrap(FileEventProvider.lastUsage(in: Data(log.utf8)))
        XCTAssertEqual(u.fiveHour, 0.38, accuracy: 1e-9); XCTAssertEqual(u.sevenDay ?? 0, 0.75, accuracy: 1e-9)
        XCTAssertNil(FileEventProvider.lastUsage(in: Data(#"{"id":"z"}"#.utf8))); XCTAssertNil(FileEventProvider.lastUsage(in: Data()))
    }

    func testTruncatedFirstLineIsSkipped() {
        let log = "ncated-garbage-from-cut\n" + #"{"type":"usage","five":0.2}"#
        XCTAssertEqual(FileEventProvider.lastUsage(in: Data(log.utf8))?.fiveHour ?? -1, 0.2, accuracy: 1e-9)
    }
}

final class SessionRecoveryTests: XCTestCase {
    private func line(_ id: String, _ status: String, pid: Int, at: Double, msg: String = "") -> String {
        #"{"id":"\#(id)","project":"\#(id)","status":"\#(status)","pid":\#(pid),"at":\#(at),"message":"\#(msg)"}"#
    }

    func testRecoversTheLastStateOfLiveSessionsOnly() {
        let log = [
            line("a", "working", pid: 10, at: 1000), line("a", "done", pid: 10, at: 2000, msg: "pronto"),   // viva, parada
            line("b", "working", pid: 20, at: 1500),                                                        // processo morto
            line("c", "done", pid: 30, at: 1200), #"{"type":"remove","id":"c"}"#,                           // encerrada
            line("d", "done", pid: 0, at: 1300),                                                            // sem pid: não dá para saber
        ].joined(separator: "\n")
        let got = FileEventProvider.recoverSessions(in: Data(log.utf8), isAlive: { $0 == 10 })
        XCTAssertEqual(got.map(\.id), ["a"])
        XCTAssertEqual(got.first?.status, .done); XCTAssertEqual(got.first?.message, "pronto")
        XCTAssertEqual(got.first?.updatedAt.timeIntervalSince1970 ?? 0, 2000, accuracy: 0.001, "usa a hora do evento, não a de agora")
    }

    func testOrdersByMostRecentActivity() {
        let log = [line("old", "done", pid: 1, at: 100), line("new", "working", pid: 2, at: 900)].joined(separator: "\n")
        XCTAssertEqual(FileEventProvider.recoverSessions(in: Data(log.utf8), isAlive: { _ in true }).map(\.id), ["new", "old"])
    }

    @MainActor func testRecoveredIdleSessionShowsHowLongAgoItStopped() {
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "a", project: "p", status: .done, startedAt: .now, updatedAt: .now.addingTimeInterval(-9 * 3600)); s.pid = 5
        store.apply(.upsert(s))
        XCTAssertEqual(SessionRow.ago(Date().timeIntervalSince(store.sessions[0].updatedAt)), "há 9 h")
    }
}

@MainActor
final class DismissTests: XCTestCase {
    private func session(_ id: String, _ st: AgentStatus, at: Date = .now) -> AgentSession {
        AgentSession(id: id, project: id, status: st, startedAt: at, updatedAt: at)
    }

    func testDismissedSessionStaysGoneUntilNewActivity() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(session("a", .done, at: .now.addingTimeInterval(-60))))
        s.dismiss("a"); XCTAssertTrue(s.sessions.isEmpty); XCTAssertEqual(s.mode, .hidden)
        s.apply(.upsert(session("a", .done, at: .now.addingTimeInterval(-30))))       // evento antigo (ex.: reconstrução)
        XCTAssertTrue(s.sessions.isEmpty, "continua removida")
        s.apply(.upsert(session("a", .working, at: .now.addingTimeInterval(5))))     // atividade nova
        XCTAssertEqual(s.sessions.map(\.id), ["a"], "voltou porque houve atividade")
    }

    func testCannotDismissWhileWaitingForYou() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(session("a", .waitingApproval))); s.dismiss("a")
        XCTAssertEqual(s.sessions.count, 1, "há um pedido pendente: não some")
    }

    func testDismissFinishedKeepsTheRest() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(session("done1", .done))); s.apply(.upsert(session("work", .working))); s.apply(.upsert(session("done2", .done)))
        XCTAssertTrue(s.hasFinished)
        s.dismissFinished()
        XCTAssertEqual(s.sessions.map(\.id), ["work"]); XCTAssertFalse(s.hasFinished)
    }

    func testDismissingTheOpenConversationReturnsToTheList() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(session("a", .done))); s.apply(.upsert(session("b", .working)))
        s.open("a"); XCTAssertEqual(s.mode, .conversation)
        s.dismiss("a"); XCTAssertEqual(s.mode, .expanded); XCTAssertNil(s.openedID)
    }

    func testDismissalsSurviveARestart() {
        let d = ScratchDefaults.make("filchr.tests.\(UUID().uuidString)")
        let first = SessionStore(provider: FakeProvider(), defaults: d)
        first.apply(.upsert(session("a", .done, at: .now.addingTimeInterval(-60)))); first.dismiss("a")
        let second = SessionStore(provider: FakeProvider(), defaults: d)
        second.apply(.upsert(session("a", .done, at: .now.addingTimeInterval(-60))))    // o app reconstrói do histórico
        XCTAssertTrue(second.sessions.isEmpty, "não ressuscita ao reabrir o app")
    }
}

final class ShortcutCatalogTests: XCTestCase {
    func testEveryShortcutIsListedOnceAndNothingIsEmpty() {
        let items = ShortcutCatalog.groups.flatMap(\.items)
        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.allSatisfy { !$0.keys.isEmpty && !$0.what.isEmpty })
        XCTAssertEqual(Set(items.map(\.keys)).count, items.count, "um atalho não aparece duas vezes")
        XCTAssertEqual(Set(ShortcutCatalog.groups.map(\.title)).count, ShortcutCatalog.groups.count)
    }

    func testTheNewShortcutsOfTheAppAreDocumented() {
        let keys = ShortcutCatalog.groups.flatMap(\.items).map(\.keys)
        XCTAssertTrue(keys.contains("⌘B"), "a barra lateral")
        XCTAssertTrue(keys.contains("⇧⌘W")); XCTAssertTrue(keys.contains("⌘P"))
    }
}

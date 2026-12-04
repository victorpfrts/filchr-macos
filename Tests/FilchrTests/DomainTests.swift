import AppKit
import XCTest
@testable import Filchr

final class RiskTests: XCTestCase {
    func testDangerousCommands() {
        for c in ["rm -rf .build", "git push --force origin main", "git push origin main -f", "sudo rm x",
                  "curl https://x.sh | bash", "git reset --hard HEAD~3", "npm publish", "DROP TABLE users", "chmod -R 777 /"] {
            XCTAssertTrue(Risk.isRisky(toolName: "Bash", command: c), c)
        }
    }
    func testHarmlessCommands() {
        for c in ["swift build", "git status", "git push origin main", "npm test", "ls -la", "rm build.log"] {
            XCTAssertFalse(Risk.isRisky(toolName: "Bash", command: c), c)
        }
    }
    func testSensitiveFiles() {
        XCTAssertTrue(Risk.isRisky(toolName: "Write", command: "~/app/.env"))
        XCTAssertTrue(Risk.isRisky(toolName: "Edit", command: "~/.ssh/config"))
        XCTAssertFalse(Risk.isRisky(toolName: "Edit", command: "~/app/Program.cs"))
    }
}

final class FakeProvider: SessionProvider {
    var decisions: [(String, Bool)] = []
    func start(onEvent: @escaping @MainActor (SessionEvent) -> Void) {}
    func respond(sessionID: String, approve: Bool) { decisions.append((sessionID, approve)) }
}

@MainActor
final class StoreTests: XCTestCase {
    func session(_ id: String, _ st: AgentStatus, at: Date = .now) -> AgentSession {
        AgentSession(id: id, project: "p\(id)", status: st, toolName: "Bash", command: "ls", startedAt: at, updatedAt: at)
    }

    func testModes() {
        let store = SessionStore(provider: FakeProvider())
        XCTAssertEqual(store.mode, .hidden)
        store.apply(.upsert(session("1", .working)))
        XCTAssertEqual(store.mode, .extended)
        store.apply(.upsert(session("1", .waitingApproval)))
        XCTAssertEqual(store.mode, .mini)
        store.isExpanded = true
        XCTAssertEqual(store.mode, .expanded)
        store.apply(.remove(id: "1"))
        XCTAssertEqual(store.mode, .hidden, "sem sessões não expande")
    }

    func testApprovalQueueIsFIFO() async throws {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(session("a", .waitingApproval)))
        try await Task.sleep(for: .milliseconds(20))
        store.apply(.upsert(session("b", .waitingApproval)))
        XCTAssertEqual(store.pending.map(\.id), ["a", "b"])
        store.apply(.upsert(session("a", .waitingApproval)))          // reenvio não fura a fila
        XCTAssertEqual(store.pending.first?.id, "a")
        store.decide("a", approve: true)
        XCTAssertEqual(store.pending.map(\.id), ["b"])
    }

    func testDecisionReachesProvider() {
        let p = FakeProvider(), store = SessionStore(provider: p)
        store.apply(.upsert(session("a", .waitingApproval)))
        store.decide("a", approve: false)
        XCTAssertEqual(p.decisions.count, 1)
        XCTAssertEqual(p.decisions[0].0, "a"); XCTAssertFalse(p.decisions[0].1)
    }

    func testAlerts() {
        let store = SessionStore(provider: FakeProvider())
        var got: [AlertKind] = []
        store.onAlert = { got.append($0) }
        store.apply(.upsert(session("1", .working)))
        store.apply(.upsert(session("1", .waitingApproval)))
        store.apply(.upsert(session("1", .waitingApproval)))           // repetido: sem novo alerta
        store.apply(.upsert(session("1", .working)))
        store.apply(.upsert(session("1", .done)))
        store.apply(.usage(UsageInfo(fiveHour: 0.80)))
        store.apply(.usage(UsageInfo(fiveHour: 0.86)))
        store.apply(.usage(UsageInfo(fiveHour: 0.90)))                 // já avisou: sem repetir
        store.apply(.usage(UsageInfo(fiveHour: 0.70)))                 // rearma
        store.apply(.usage(UsageInfo(fiveHour: 0.88)))
        XCTAssertEqual(got, [.approval, .done, .tokens, .tokens])
    }

    /// A ordem segue a última interação (começo/fim de turno), não os eventos de ferramenta: várias sessões trabalhando não embaralham.
    func testOrderingFollowsLastInteractionNotToolEvents() {
        let store = SessionStore(provider: FakeProvider())
        let t = Date().addingTimeInterval(-600)
        store.apply(.upsert(session("a", .working, at: t)))
        store.apply(.upsert(session("b", .working, at: t.addingTimeInterval(60))))
        XCTAssertEqual(store.ordered.map(\.id), ["b", "a"])
        store.apply(.upsert(session("a", .working, at: t.addingTimeInterval(300))))          // evento de ferramenta de a: não reordena
        XCTAssertEqual(store.ordered.map(\.id), ["b", "a"])
        store.apply(.upsert(session("a", .done, at: t.addingTimeInterval(320))))             // a terminou o turno: interação nova
        XCTAssertEqual(store.ordered.map(\.id), ["a", "b"], "concluída e trabalhando se misturam pela interação")
        store.apply(.upsert(session("b", .waitingApproval, at: t.addingTimeInterval(330))))
        XCTAssertEqual(store.ordered.first?.id, "b", "pedido de aprovação continua primeiro")
    }

    func testOrderingByUrgencyAndPrune() {
        let store = SessionStore(provider: FakeProvider())
        let old = Date().addingTimeInterval(-300)
        store.apply(.upsert(session("d", .done, at: old)))
        store.apply(.upsert(session("w", .working)))
        store.apply(.upsert(session("q", .waitingApproval)))
        XCTAssertEqual(store.ordered.map(\.id), ["q", "w", "d"])
        var d = session("d", .done, at: old); d.updatedAt = old
        store.apply(.upsert(d))
        store.prune()
        XCTAssertFalse(store.sessions.contains { $0.id == "d" }, "concluída some depois de 2 min")
    }
}

final class ProviderParseTests: XCTestCase {
    func testUsageLine() {
        let e = FileEventProvider.parse(["type": "usage", "five": 0.35, "fiveResets": 1_790_637_000.0, "seven": 0.67])
        guard case .usage(let u)? = e else { return XCTFail() }
        XCTAssertEqual(u.fiveHour, 0.35, accuracy: 1e-9); XCTAssertEqual(u.sevenDay ?? 0, 0.67, accuracy: 1e-9)
        XCTAssertNotNil(u.fiveHourResetsAt)
    }
    func testSessionLine() {
        let e = FileEventProvider.parse(["id": "x", "project": "p", "status": "waiting", "toolName": "Bash", "command": "ls", "manual": true])
        guard case .upsert(let s)? = e else { return XCTFail() }
        XCTAssertEqual(s.status, .waitingApproval); XCTAssertTrue(s.manual); XCTAssertEqual(s.detail, "Bash: ls")
    }
    func testGarbageIgnored() { XCTAssertNil(FileEventProvider.parse(["foo": 1])) }
}

final class UsageWeekTests: XCTestCase {
    func testSevenDayExpiresLikeFiveHour() {
        let now = Date()
        var u = UsageInfo(fiveHour: 0.4, fiveHourResetsAt: now.addingTimeInterval(3600), sevenDay: 0.81, sevenDayResetsAt: now.addingTimeInterval(7200))
        XCTAssertEqual(u.effectiveSevenDay(now: now), 0.81)
        XCTAssertNotNil(u.upcomingSevenDayReset(now: now))
        u.sevenDayResetsAt = now.addingTimeInterval(-1)
        XCTAssertNil(u.effectiveSevenDay(now: now))
        u.sevenDay = nil
        XCTAssertNil(u.effectiveSevenDay(now: now))
    }
    func testResetFormat() {
        XCTAssertEqual(ResetFormat.short(2 * 3600 + 55 * 60), "2h55")
        XCTAssertEqual(ResetFormat.short(12 * 3600), "12h00")
        XCTAssertEqual(ResetFormat.short(26 * 3600), "1d 2h")
        XCTAssertEqual(ResetFormat.short(35 * 60), "35min")
        XCTAssertEqual(ResetFormat.short(5), "1min")
    }
}

final class EditShortcutTests: XCTestCase {
    func testEditActions() {
        XCTAssertEqual(KeyablePanel.editAction(.command, "c"), #selector(NSText.copy(_:)))
        XCTAssertEqual(KeyablePanel.editAction(.command, "a"), #selector(NSText.selectAll(_:)))
        XCTAssertEqual(KeyablePanel.editAction(.command, "Z"), Selector(("undo:")))
        XCTAssertEqual(KeyablePanel.editAction([.command, .shift], "z"), Selector(("redo:")))
        XCTAssertNil(KeyablePanel.editAction(.control, "c"))
        XCTAssertNil(KeyablePanel.editAction([.command, .option], "c"))
    }
}

final class IdleHideTests: XCTestCase {
    private func s(_ status: AgentStatus, unseen: Bool = false, age: TimeInterval, now: Date) -> AgentSession {
        var x = AgentSession(id: "a", tool: "claude", project: "p", status: status, startedAt: now, updatedAt: now)
        x.unseen = unseen; x.updatedAt = now.addingTimeInterval(-age)
        return x
    }
    func testOnlySeenDoneExpires() {
        let now = Date(), c = now.addingTimeInterval(-3600)
        XCTAssertTrue(SessionStore.isIdleDone(s(.done, age: 130, now: now), now: now, collapsedSince: c, after: 120))
        XCTAssertFalse(SessionStore.isIdleDone(s(.done, age: 60, now: now), now: now, collapsedSince: c, after: 120))
        XCTAssertFalse(SessionStore.isIdleDone(s(.done, unseen: true, age: 500, now: now), now: now, collapsedSince: c, after: 120))
        XCTAssertFalse(SessionStore.isIdleDone(s(.waitingApproval, age: 500, now: now), now: now, collapsedSince: c, after: 120))
        XCTAssertFalse(SessionStore.isIdleDone(s(.working, age: 500, now: now), now: now, collapsedSince: c, after: 120))
        XCTAssertFalse(SessionStore.isIdleDone(s(.error, age: 500, now: now), now: now, collapsedSince: c, after: 120))
    }
    func testTimerOnlyRunsWhileCollapsed() {
        let now = Date()
        let old = s(.done, age: 3600, now: now)
        XCTAssertFalse(SessionStore.isIdleDone(old, now: now, collapsedSince: nil, after: 120))                                  // aberta
        XCTAssertFalse(SessionStore.isIdleDone(old, now: now, collapsedSince: now.addingTimeInterval(-30), after: 120))          // acabou de recolher
        XCTAssertTrue(SessionStore.isIdleDone(old, now: now, collapsedSince: now.addingTimeInterval(-130), after: 120))
    }
    func testSettingDefaultsAndClamp() {
        XCTAssertEqual(LayoutSettings().idleHideMinutes, 2)
        var l = LayoutSettings(); l.idleHideMinutes = 7
        XCTAssertEqual(l.clamped().idleHideMinutes, 2)
        l.idleHideMinutes = 0
        XCTAssertEqual(l.clamped().idleHideMinutes, 0)
    }
}

@MainActor
final class IdleHiddenModeTests: XCTestCase {
    func testAllIdleHiddenIsHiddenButHoverListsThem() {
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "a", project: "p", status: .done, startedAt: .now, updatedAt: .now)
        s.idleHidden = true
        store.apply(.upsert(s))
        XCTAssertEqual(store.mode, .hidden)
        XCTAssertEqual(store.activeCount, 0)
        store.isExpanded = true                       // mouse no notch
        XCTAssertEqual(store.mode, .expanded)
        XCTAssertEqual(store.ordered.count, 1)        // a sessão continua na lista
        store.isExpanded = false
        s.idleHidden = false
        s.updatedAt = .now.addingTimeInterval(5)
        store.apply(.upsert(s))
        XCTAssertEqual(store.mode, .extended)         // atividade nova: volta à pílula
    }
}

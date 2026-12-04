import XCTest
import SwiftUI
@testable import Filchr

@MainActor
final class ActivityPhaseTests: XCTestCase {
    private func s(_ id: String, _ st: AgentStatus, _ ph: AgentPhase, age: TimeInterval = 0) -> AgentSession {
        var x = AgentSession(id: id, project: id, status: st, startedAt: .now, updatedAt: .now.addingTimeInterval(-age)); x.phase = ph; return x
    }

    func testMostActivePhaseWins() {
        let store = SessionStore(provider: FakeProvider())
        XCTAssertEqual(store.activity, .idle)
        store.apply(.upsert(s("a", .working, .thinking))); XCTAssertEqual(store.activity, .thinking)
        store.apply(.upsert(s("b", .working, .tool)));     XCTAssertEqual(store.activity, .tool, "ferramenta > pensando")
        store.apply(.upsert(s("b", .working, .idle)));     XCTAssertEqual(store.activity, .thinking)
    }

    func testOnlyWorkingSessionsCount() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("done", .done, .tool)))            // concluída: fase antiga não conta
        store.apply(.upsert(s("ask", .waitingApproval, .tool)))  // esperando você: não é atividade
        XCTAssertEqual(store.activity, .idle)
    }

    func testStaleWorkingSessionStopsCounting() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("old", .working, .thinking, age: 11 * 60)))   // sem eventos há 11 min (ex.: você deu Esc)
        XCTAssertEqual(store.activity, .idle)
        store.apply(.upsert(s("new", .working, .thinking, age: 30))); XCTAssertEqual(store.activity, .thinking)
    }

    func testDecisionSetsTheNextPhase() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(s("a", .waitingApproval, .idle))); store.decide("a", approve: true)
        XCTAssertEqual(store.sessions[0].phase, .tool, "aprovado: a ferramenta vai rodar")
        store.apply(.upsert(s("b", .waitingApproval, .idle))); store.decide("b", approve: false)
        XCTAssertEqual(store.sessions.first { $0.id == "b" }?.phase, .thinking, "negado: o modelo segue")
    }

    func testHookMarksEachEventWithItsPhase() {
        XCTAssertEqual(HookCommand.phase(forEvent: "PreToolUse"), "tool")
        XCTAssertEqual(HookCommand.phase(forEvent: "PostToolUse"), "thinking", "acabou a ferramenta: o modelo volta a pensar")
        XCTAssertEqual(HookCommand.phase(forEvent: "UserPromptSubmit"), "thinking")
        for e in ["SessionStart", "Stop", "StopFailure", "SessionEnd"] { XCTAssertEqual(HookCommand.phase(forEvent: e), "idle", e) }
    }

    func testEventsParsePhaseAndOldEventsFallBackToTheStatus() {
        guard case .upsert(let a)? = FileEventProvider.parse(["id": "x", "status": "working", "phase": "tool"]) else { return XCTFail() }
        XCTAssertEqual(a.phase, .tool)
        guard case .upsert(let b)? = FileEventProvider.parse(["id": "x", "status": "working"]) else { return XCTFail() }
        XCTAssertEqual(b.phase, .thinking, "evento antigo, sem fase: trabalhando = pensando")
        guard case .upsert(let c)? = FileEventProvider.parse(["id": "x", "status": "done"]) else { return XCTFail() }
        XCTAssertEqual(c.phase, .idle)
    }
}

final class ActivityMotionTests: XCTestCase {
    func testStarRotatesOnlyWhileRunningATool() {
        XCTAssertEqual(ActivityMotion.starRotation(.idle, t: 1), 0); XCTAssertEqual(ActivityMotion.starRotation(.thinking, t: 1), 0)
        XCTAssertEqual(ActivityMotion.starRotation(.tool, t: 0), 0)
        XCTAssertEqual(ActivityMotion.starRotation(.tool, t: ActivityMotion.spinPeriod / 2), 180, accuracy: 1e-9)
    }

    func testStarBreathesOnlyWhileThinkingAndStaysInRange() {
        XCTAssertEqual(ActivityMotion.starBreath(.tool, t: 0.3).scale, 1); XCTAssertEqual(ActivityMotion.starBreath(.idle, t: 0.3).opacity, 1)
        for i in 0..<40 {
            let b = ActivityMotion.starBreath(.thinking, t: Double(i) * 0.1)
            XCTAssertTrue((0.55...1.0).contains(b.opacity)); XCTAssertTrue((0.9...1.08).contains(b.scale))
        }
    }

    func testGlowIsFasterForToolsAndRestsWhenIdle() {
        XCTAssertLessThan(ActivityMotion.glowPeriod(.tool), ActivityMotion.glowPeriod(.thinking))
        XCTAssertEqual(ActivityMotion.glowProgress(.idle, t: 5), 0)
        for p in [AgentPhase.thinking, .tool] { for i in 0..<30 { XCTAssertTrue((0.0..<1.0).contains(ActivityMotion.glowProgress(p, t: Double(i) * 0.37))) } }
    }
}

@MainActor
final class GlowSettingTests: XCTestCase {
    func testOnByDefaultAndTolerantDecoding() throws {
        XCTAssertTrue(LayoutSettings().activityGlow)
        let old = try JSONDecoder().decode(LayoutSettings.self, from: Data(#"{"wing":48,"soundOn":false}"#.utf8))   // salvo antes deste ajuste existir
        XCTAssertTrue(old.activityGlow, "campo ausente: padrão ligado"); XCTAssertEqual(old.wing, 48); XCTAssertFalse(old.soundOn)
    }

    func testResetBehaviorGroupTurnsItBackOn() {
        let p = Preferences(defaults: ScratchDefaults.make("filchr.tests.\(UUID().uuidString)"))
        p.settings.activityGlow = false; p.settings.wing = 70
        p.reset(.behavior); XCTAssertTrue(p.settings.activityGlow); XCTAssertEqual(p.settings.wing, 70, "outros grupos intocados")
    }

    func testPersists() {
        let d = ScratchDefaults.make("filchr.tests.\(UUID().uuidString)")
        Preferences(defaults: d).settings.activityGlow = false
        XCTAssertFalse(Preferences(defaults: d).settings.activityGlow)
    }
}

final class ListActivityMotionTests: XCTestCase {
    func testDotBreathesOnlyWhileThinking() {
        XCTAssertEqual(ActivityMotion.dotOpacity(.tool, t: 0.4), 1); XCTAssertEqual(ActivityMotion.dotOpacity(.idle, t: 0.4), 1)
        for i in 0..<40 { XCTAssertTrue((0.4...1.0).contains(ActivityMotion.dotOpacity(.thinking, t: Double(i) * 0.09))) }
    }

    func testRingSpinsOnlyForTools() {
        XCTAssertEqual(ActivityMotion.ringRotation(.thinking, t: 0.3), 0)
        XCTAssertEqual(ActivityMotion.ringRotation(.tool, t: ActivityMotion.ringPeriod / 2), 180, accuracy: 1e-9)
        XCTAssertLessThan(ActivityMotion.ringPeriod, ActivityMotion.spinPeriod, "o anel é mais rápido que a estrela da pílula")
    }

    func testShimmerSweepsAcrossAndRepeats() {
        XCTAssertEqual(ActivityMotion.shimmerStart(t: 0), -1, accuracy: 1e-9)
        XCTAssertEqual(ActivityMotion.shimmerStart(t: ActivityMotion.shimmerPeriod / 2), 0, accuracy: 1e-9)
        for i in 0..<30 { XCTAssertTrue((-1.0..<1.0).contains(ActivityMotion.shimmerStart(t: Double(i) * 0.31))) }
    }
}

@MainActor
final class LivePhaseTests: XCTestCase {
    private func s(_ st: AgentStatus, _ ph: AgentPhase, age: TimeInterval = 0) -> AgentSession {
        var x = AgentSession(id: "a", project: "a", status: st, startedAt: .now, updatedAt: .now.addingTimeInterval(-age)); x.phase = ph; return x
    }
    func testRowPhaseFollowsTheSessionOnlyWhileItIsWorkingAndRecent() {
        let store = SessionStore(provider: FakeProvider())
        XCTAssertEqual(store.livePhase(s(.working, .tool)), .tool)
        XCTAssertEqual(store.livePhase(s(.working, .thinking)), .thinking)
        XCTAssertEqual(store.livePhase(s(.done, .tool)), .idle, "concluída: sem animação")
        XCTAssertEqual(store.livePhase(s(.waitingApproval, .tool)), .idle, "esperando você: sem animação")
        XCTAssertEqual(store.livePhase(s(.working, .thinking, age: 11 * 60)), .idle, "parada há muito (ex.: Esc): não anima")
    }
}

@MainActor
final class ListActivitySnapshotTests: XCTestCase {
    func testRenderRowsInEachPhase() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider())
        func session(_ id: String, _ project: String, _ st: AgentStatus, _ ph: AgentPhase, tool: String = "", cmd: String = "", msg: String = "", ago: TimeInterval = 5) -> AgentSession {
            var x = AgentSession(id: id, project: project, status: st, toolName: tool, command: cmd, message: msg, startedAt: .now.addingTimeInterval(-393), updatedAt: .now.addingTimeInterval(-ago)); x.phase = ph; return x
        }
        store.apply(.upsert(session("t", "Filchr", .working, .tool, tool: "Bash", cmd: "swift build --configuration release")))
        store.apply(.upsert(session("p", "api-v2-hoodie-plus", .working, .thinking, tool: "Read", cmd: "old.swift")))
        store.apply(.upsert(session("d", "acme-backend", .done, .idle, msg: "Concluído: 14 testes passando", ago: 360)))
        store.isExpanded = true
        let h = NotchLayout().size(.expanded, notch: notch, sessions: store.ordered).height + 8
        let v = ZStack(alignment: .top) { Color(white: 0.16); NotchView(store: store, notch: notch) }.frame(width: 560, height: h)
        let r = ImageRenderer(content: v); r.scale = 2
        let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
        try png?.write(to: URL(fileURLWithPath: "\(dir)/10-list-activity.png"))
    }
}

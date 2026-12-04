import SwiftUI
import XCTest
@testable import Filchr

@MainActor
final class DoneFlashCountTests: XCTestCase {
    func testEachCompletionBumpsTheCounter() {
        let s = SessionStore(provider: FakeProvider())
        let a = s.doneFlashCount
        var x = AgentSession(id: "1", project: "p", cwd: "/", status: .working, startedAt: .now, updatedAt: .now)
        s.apply(.upsert(x))
        x.status = .done; x.message = "ok"
        s.apply(.upsert(x))
        XCTAssertEqual(s.doneFlashCount, a + 1, "concluiu: uma nova piscada")
        var y = AgentSession(id: "2", project: "q", cwd: "/", status: .working, startedAt: .now, updatedAt: .now)
        s.apply(.upsert(y)); y.status = .done; s.apply(.upsert(y))
        XCTAssertEqual(s.doneFlashCount, a + 2, "outra conclusão durante o destaque pisca de novo")
    }
}

final class PillFlashSequenceTests: XCTestCase {
    func testDoneBlinksTwiceAndEndsOff() {
        let s = PillFlash.steps()
        XCTAssertEqual(s.map(\.on), [true, false, true, false], "acende, apaga, acende, apaga")
        XCTAssertEqual(s.last?.on, false, "termina apagada: a pílula volta ao preto")
    }
    func testTheWholeBlinkIsShortEnoughToNotBeAnnoying() {
        XCTAssertLessThan(PillFlash.totalSeconds, 2.0)
        XCTAssertGreaterThan(PillFlash.totalSeconds, 1.0)
    }
    func testAtLeastOneBlink() {
        XCTAssertEqual(PillFlash.steps(blinks: 0).map(\.on), [true, false])
        XCTAssertEqual(PillFlash.steps(blinks: 3).count, 6)
    }
}

import XCTest
@testable import Filchr

final class DebouncerTests: XCTestCase {
    func testOnlyTheLastCallInABurstRuns() {
        let d = Debouncer(), done = expectation(description: "roda uma vez")
        var calls: [Int] = []
        for i in 1...5 { d.schedule(after: 0.1) { calls.append(i); if i == 5 { done.fulfill() } } }
        wait(for: [done], timeout: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(calls, [5], "cada tecla reinicia a espera; só a última salva")
    }

    func testCancelDropsThePendingCall() {
        let d = Debouncer()
        var ran = false
        d.schedule(after: 0.05) { ran = true }
        d.cancel()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(ran)
    }
}

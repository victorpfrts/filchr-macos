import XCTest
@testable import Filchr

final class NoteLabelsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func note(pinned: Bool = false, expires: TimeInterval? = nil, origin: String? = nil, deleted: TimeInterval? = nil, updated: TimeInterval = 0) -> Note {
        Note(id: "1", text: "x", createdAt: now, updatedAt: now.addingTimeInterval(updated), expiresAt: expires.map { now.addingTimeInterval($0) },
             pinned: pinned, origin: origin, deletedAt: deleted.map { now.addingTimeInterval($0) })
    }

    func testAge() {
        XCTAssertEqual(NoteLabels.age(10), "agora")
        XCTAssertEqual(NoteLabels.age(5 * 60), "há 5 min")
        XCTAssertEqual(NoteLabels.age(2 * 3600), "há 2 h")
        XCTAssertEqual(NoteLabels.age(3 * 86_400 + 5), "há 3 d")
        XCTAssertEqual(NoteLabels.age(-5), "agora", "relógio adiantado não vira número negativo")
    }

    func testRemainingRoundsUpSoItNeverShowsZero() {
        XCTAssertEqual(NoteLabels.remaining(20), "1 min")
        XCTAssertEqual(NoteLabels.remaining(35 * 60), "35 min")
        XCTAssertEqual(NoteLabels.remaining(2 * 3600 - 10), "2 h")
        XCTAssertEqual(NoteLabels.remaining(6 * 86_400 - 10), "6 d")
    }

    func testExpiryBadgeOnlyInTheLast24HoursAndNeverForPinnedOrTrashed() {
        XCTAssertEqual(NoteLabels.expiryBadge(note(expires: 2 * 3600), now: now), "expira em 2 h")
        XCTAssertNil(NoteLabels.expiryBadge(note(expires: 3 * 86_400), now: now), "longe: sem selo")
        XCTAssertNil(NoteLabels.expiryBadge(note(pinned: true, expires: 3600), now: now))
        XCTAssertNil(NoteLabels.expiryBadge(note(expires: 3600, deleted: 0), now: now))
        XCTAssertNil(NoteLabels.expiryBadge(note(expires: -5), now: now), "já venceu")
    }

    func testSubtitleSaysWhoAndWhen() {
        XCTAssertEqual(NoteLabels.subtitle(note(updated: -600), now: now), "você · há 10 min")
        XCTAssertEqual(NoteLabels.subtitle(note(pinned: true, origin: "Claude Code", updated: -7200), now: now), "fixada · Claude Code · há 2 h")
    }

    func testExpiryLineAndTrashLine() {
        XCTAssertEqual(NoteLabels.expiryLine(note(pinned: true), now: now), "fixada, não expira")
        XCTAssertEqual(NoteLabels.expiryLine(note(), now: now), "sem prazo")
        XCTAssertEqual(NoteLabels.expiryLine(note(expires: 7 * 86_400 - 10), now: now), "expira em 7 d")
        XCTAssertEqual(NoteLabels.trashLine(note(deleted: -2 * 86_400), now: now, retention: 7 * 86_400), "apagada há 2 d · some em 5 d")
    }
}

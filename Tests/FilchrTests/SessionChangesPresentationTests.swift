import XCTest
@testable import Filchr

final class SessionChangesPresentationTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private func session(started: TimeInterval) -> AgentSession {
        AgentSession(id: "1", project: "p", cwd: "/r", status: .done, startedAt: Date(timeIntervalSince1970: started), updatedAt: Date(timeIntervalSince1970: started))
    }
    private func baseline(at: TimeInterval) -> SessionBaseline { SessionBaseline(sessionID: "1", repo: "/r", tree: "t", createdAt: Date(timeIntervalSince1970: at)) }

    func testTitleShowsTheCountOnceItIsKnown() {
        XCTAssertEqual(SessionChangesPresentation.title(count: 3), "Sessão · 3")
        XCTAssertEqual(SessionChangesPresentation.title(count: 0), "Sessão · 0")
        XCTAssertEqual(SessionChangesPresentation.title(count: nil), "Sessão", "ainda calculando")
    }

    func testCaptionAdmitsWhenTheSnapshotWasTakenAfterTheSessionStarted() {
        let started: TimeInterval = 1_700_000_000        // 22:13:20 UTC
        XCTAssertEqual(SessionChangesPresentation.caption(baseline: baseline(at: started + 5), session: session(started: started), timeZone: utc),
                       "Desde o início da sessão (22:13)", "o retrato saiu junto com o início da sessão")
        XCTAssertEqual(SessionChangesPresentation.caption(baseline: baseline(at: started + 3_600), session: session(started: started), timeZone: utc),
                       "Desde 23:13, quando o Filchr viu a sessão", "o app abriu no meio da sessão: não finge que é o início")
        XCTAssertEqual(SessionChangesPresentation.caption(baseline: baseline(at: started), session: nil, timeZone: utc), "Desde o início da sessão (22:13)")
    }

    func testEmptyText() {
        XCTAssertEqual(SessionChangesPresentation.emptyText(baseline: baseline(at: 1_700_000_000), timeZone: utc), "Nada mudou desde 22:13.")
    }
}

/// O diff entre dois retratos passa pelo ChangesStore como qualquer outro diff.
@MainActor
final class SessionDiffThroughTheStoreTests: XCTestCase {
    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    func testOpeningADiffWithARangeComparesTheTwoSnapshots() async throws {
        let objects = FileManager.default.temporaryDirectory.appendingPathComponent("sd-objs-\(UUID().uuidString)")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: objects) }
        git(dir, "init", "-q")
        try "um\ndois\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")
        let start = try XCTUnwrap(GitSnapshot.capture(repo: dir.path, objects: objects))
        try "um\nDOIS\ntres\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let now = try XCTUnwrap(GitSnapshot.capture(repo: dir.path, objects: objects))

        let store = ChangesStore()          // o leitor padrão: com `range`, usa os retratos
        store.openDiff(DiffTarget(repo: dir.path, path: "a.txt", untracked: false, range: SnapshotRange(from: start, to: now, objects: objects.path)))
        for _ in 0..<300 where store.diff == .loading { try? await Task.sleep(for: .milliseconds(10)) }
        guard case .ready(let f) = store.diff else { return XCTFail("esperava o diff, veio \(store.diff)") }
        XCTAssertEqual(f.added, 2); XCTAssertEqual(f.removed, 1)
        XCTAssertEqual(f.hunks.flatMap(\.lines).filter { $0.kind == .added }.map(\.text), ["DOIS", "tres"])
    }
}

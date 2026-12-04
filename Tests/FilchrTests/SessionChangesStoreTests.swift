import XCTest
@testable import Filchr

/// Conta quantas vezes cada leitura foi chamada (de qualquer fila).
private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var n: [String: Int] = [:]
    func hit(_ k: String) { lock.lock(); n[k, default: 0] += 1; lock.unlock() }
    func count(_ k: String) -> Int { lock.lock(); defer { lock.unlock() }; return n[k, default: 0] }
}

@MainActor
final class SessionChangesStoreTests: XCTestCase {
    private func session(_ id: String, cwd: String = "/repo/sub", status: AgentStatus = .working, updated: TimeInterval = 0) -> AgentSession {
        AgentSession(id: id, project: "p", cwd: cwd, status: status, startedAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: updated))
    }
    private func settle(_ until: @MainActor () -> Bool) async { for _ in 0..<300 where !until() { try? await Task.sleep(for: .milliseconds(10)) } }
    private func tmp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("scs-\(UUID().uuidString).json") }

    private func make(calls: Calls = Calls(), store: URL? = nil, clock: @escaping () -> Date = { Date() }) -> SessionChangesStore {
        SessionChangesStore(storeURL: store, root: FileManager.default.temporaryDirectory.appendingPathComponent("scs-root-never-used"),
            capture: { dir, _ in
                calls.hit("capture")
                guard dir.hasPrefix("/repo") else { return nil }          // fora de um repositório
                return ("/repo", "tree\(calls.count("capture"))")
            },
            compare: { _, from, to, _ in
                calls.hit("compare")
                return from == to ? [] : [SessionChange(path: "a.txt", status: "M", added: 1, removed: 0)]
            },
            now: clock)
    }

    func testANewSessionGetsItsStartingSnapshotOnce() async {
        let calls = Calls(); let s = make(calls: calls)
        s.observe([session("1")]); s.observe([session("1")]); s.observe([session("1")])
        await settle { s.baselines["1"] != nil }
        XCTAssertEqual(s.baselines["1"]?.repo, "/repo"); XCTAssertEqual(s.baselines["1"]?.tree, "tree1")
        s.observe([session("1")]); try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(calls.count("capture"), 1, "um retrato só, mesmo com a lista mudando várias vezes")
    }

    func testFolderWithoutGitIsNotRetriedAndEmptyCwdIsIgnored() async {
        let calls = Calls(); let s = make(calls: calls)
        s.observe([session("1", cwd: "/tmp/sem-git"), session("2", cwd: "")])
        await settle { calls.count("capture") >= 1 }
        s.observe([session("1", cwd: "/tmp/sem-git"), session("2", cwd: "")]); try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(calls.count("capture"), 1, "sem git: não tenta de novo; sem pasta: nem tenta")
        XCTAssertTrue(s.baselines.isEmpty)
    }

    func testRefreshComparesAgainstTheStartAndThrottles() async {
        let calls = Calls(); let t0 = Date(timeIntervalSince1970: 1_000); var clock = t0
        let s = make(calls: calls, clock: { clock })
        s.observe([session("1")]); await settle { s.baselines["1"] != nil }
        s.refresh(sessionID: "1"); await settle { s.results["1"] != nil }
        let set = s.results["1"]
        XCTAssertEqual(set?.from, "tree1"); XCTAssertEqual(set?.to, "tree2"); XCTAssertEqual(set?.rows.map(\.path), ["a.txt"]); XCTAssertEqual(set?.rows.first?.code, "M")
        s.refresh(sessionID: "1"); try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(calls.count("compare"), 1, "dentro do intervalo, não relê")
        clock = t0.addingTimeInterval(SessionChangesStore.minRefreshInterval + 1)
        s.refresh(sessionID: "1"); await settle { calls.count("compare") == 2 }
        XCTAssertEqual(calls.count("compare"), 2, "passado o intervalo, relê")
        s.refresh(sessionID: "1", force: true); await settle { calls.count("compare") == 3 }
        XCTAssertEqual(calls.count("compare"), 3, "force ignora o intervalo")
        s.refresh(sessionID: "desconhecida"); XCTAssertNil(s.results["desconhecida"])
    }

    func testFinishingASessionRefreshesItsChanges() async {
        let s = make()
        s.observe([session("1", status: .working)]); await settle { s.baselines["1"] != nil }
        XCTAssertNil(s.results["1"])
        s.observe([session("1", status: .done)])
        await settle { s.results["1"] != nil }
        XCTAssertNotNil(s.results["1"], "ao concluir, as mudanças já estão calculadas para o botão \"Ver mudanças\"")
    }

    func testBaselinesSurviveARestartAndOldOnesAreDropped() async {
        let url = tmp(); defer { try? FileManager.default.removeItem(at: url) }
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        let a = make(store: url, clock: { now })
        a.observe([session("1")]); await settle { a.baselines["1"] != nil }
        let b = make(store: url, clock: { now })
        XCTAssertEqual(b.baselines["1"]?.tree, "tree1", "o retrato do início continua depois de reiniciar o app")
        let later = now.addingTimeInterval(Double(SessionChangesStore.keepDays + 1) * 86_400)
        let c = make(store: url, clock: { later })
        XCTAssertTrue(c.baselines.isEmpty, "retrato velho demais sai")
    }

    func testAProjectRegisteredThroughASymlinkStillFindsItsSession() async throws {
        // O git devolve o caminho real; a lista de projetos pode ter o caminho do atalho (iCloud, volumes, /var → /private/var).
        let real = FileManager.default.temporaryDirectory.appendingPathComponent("scs-real-\(UUID().uuidString)")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("scs-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: real.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: real); try? FileManager.default.removeItem(at: link) }
        let realPath = SessionChangesStore.canonical(real.path)
        let s = SessionChangesStore(storeURL: nil, capture: { _, _ in (realPath, "t1") }, compare: { _, _, _, _ in [] })
        let session = self.session("1", cwd: link.path)
        s.observe([session]); await settle { s.baselines["1"] != nil }
        XCTAssertEqual(s.latest(inRepo: link.path, among: [session])?.session.id, "1", "o projeto registrado pelo atalho acha a sessão")
        XCTAssertEqual(s.latest(inRepo: real.path, among: [session])?.session.id, "1", "e pelo caminho real também")
        XCTAssertNil(s.latest(inRepo: NSTemporaryDirectory() + "outro", among: [session]))
    }

    // MARK: disco

    func testEachSessionHasItsOwnObjectsFolderWithASafeName() {
        let root = URL(fileURLWithPath: "/tmp/snaps")
        XCTAssertEqual(GitSnapshot.objects(for: "abc-123", root: root).path, "/tmp/snaps/abc-123/objects")
        XCTAssertEqual(GitSnapshot.directoryName(for: "a/b:c d"), "a_b_c_d", "o id vira nome de pasta: nada de barra ou espaço")
        XCTAssertNotEqual(GitSnapshot.objects(for: "1", root: root), GitSnapshot.objects(for: "2", root: root))
    }

    func testDiskPlanDeletesOrphansAndEvictsTheOldestOverTheLimit() {
        func b(_ id: String, _ t: TimeInterval) -> SessionBaseline { SessionBaseline(sessionID: id, repo: "/r", tree: "t", createdAt: Date(timeIntervalSince1970: t)) }
        let dirs = [(name: "s1", bytes: 100), (name: "s2", bytes: 100), (name: "s3", bytes: 100), (name: "orfa", bytes: 50)]
        let base = [b("s1", 1), b("s2", 2), b("s3", 3)]
        let within = SessionChangesStore.diskPlan(dirs: dirs, baselines: base, maxBytes: 1_000)
        XCTAssertEqual(within, SessionChangesStore.DiskPlan(deleteDirs: ["orfa"], dropBaselines: []), "dentro do limite, só a pasta sem retrato sai")
        let over = SessionChangesStore.diskPlan(dirs: dirs, baselines: base, maxBytes: 150)
        XCTAssertEqual(over.deleteDirs, ["orfa", "s1", "s2"], "passou do limite: saem as mais antigas até caber")
        XCTAssertEqual(over.dropBaselines, ["s1", "s2"])
        let none = SessionChangesStore.diskPlan(dirs: [], baselines: [b("s1", 1)], maxBytes: 10)
        XCTAssertEqual(none, SessionChangesStore.DiskPlan(deleteDirs: [], dropBaselines: []), "retrato sem pasta no disco não causa nada")
    }

    func testPruneDiskRemovesOrphanFoldersAndOldestSessionsOverTheLimit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scs-prune-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var clock = Date(timeIntervalSince1970: 1_000)
        let s = SessionChangesStore(storeURL: nil, root: root, capture: { _, _ in ("/repo", "t") }, compare: { _, _, _, _ in [] }, now: { clock })
        s.observe([session("velho")]); await settle { s.baselines["velho"] != nil }
        clock = Date(timeIntervalSince1970: 2_000)
        s.observe([session("novo")]); await settle { s.baselines["novo"] != nil }
        func fill(_ name: String, bytes: Int) throws {
            let dir = root.appendingPathComponent(name).appendingPathComponent("objects")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(count: bytes).write(to: dir.appendingPathComponent("x"))
        }
        try fill("velho", bytes: 600); try fill("novo", bytes: 600); try fill("orfa", bytes: 600)
        s.pruneDisk(maxBytes: 1_000)
        await settle { !FileManager.default.fileExists(atPath: root.appendingPathComponent("velho").path) && s.baselines["velho"] == nil }
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        XCTAssertEqual(left, ["novo"], "a órfã e a sessão mais antiga (acima do limite) saíram; a nova ficou")
        XCTAssertNotNil(s.baselines["novo"]); XCTAssertNil(s.baselines["velho"], "e o retrato antigo também saiu da lista")
    }

    func testTheLatestSessionOfARepositoryIsTheOneTheProjectShows() async {
        let s = make()
        let old = session("old", updated: 10), new = session("new", updated: 50), other = session("other", cwd: "/repo/x", updated: 99)
        s.observe([old, new, other]); await settle { s.baselines.count == 3 }
        XCTAssertEqual(s.latest(inRepo: "/repo", among: [old, new, other])?.session.id, "other", "a mais recente do repositório")
        XCTAssertEqual(s.latest(inRepo: "/repo", among: [old, new])?.session.id, "new")
        XCTAssertNil(s.latest(inRepo: "/outro", among: [old, new]))
    }
}

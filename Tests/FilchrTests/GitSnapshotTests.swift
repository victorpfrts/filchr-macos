import XCTest
@testable import Filchr

/// Os retratos do projeto: o que mudou desde o início de uma sessão, sem tocar no repositório do usuário.
final class GitSnapshotTests: XCTestCase {
    private var objects: URL!

    override func setUp() {
        objects = FileManager.default.temporaryDirectory.appendingPathComponent("snap-objs-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: objects) }

    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    private func repo() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        try write(dir, "a.txt", "um\n"); try write(dir, "b.txt", "b\n"); try write(dir, ".gitignore", "build/\n")
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")
        return dir
    }
    private func write(_ dir: URL, _ rel: String, _ text: String) throws {
        let url = dir.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func objectCount(_ dir: URL) -> Int {
        (FileManager.default.enumerator(atPath: dir.appendingPathComponent(".git/objects").path)?.allObjects as? [String] ?? []).count
    }
    private func capture(_ dir: URL) throws -> String { try XCTUnwrap(GitSnapshot.capture(repo: dir.path, objects: objects)) }
    private func changes(_ dir: URL, _ a: String, _ b: String) throws -> [SessionChange] { try XCTUnwrap(GitSnapshot.changes(repo: dir.path, from: a, to: b, objects: objects)) }

    func testOnlyWhatChangedAfterTheSnapshotAppears() throws {
        let dir = try repo()
        // o que já estava sujo quando a sessão começou
        try write(dir, "a.txt", "sujo\n"); try write(dir, "u.txt", "u\n")
        let start = try capture(dir)
        // o que acontece na sessão
        try write(dir, "b.txt", "b2\n"); try write(dir, "novo.txt", "n\n"); try write(dir, "build/out.o", "ignorado\n")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("a.txt"))
        let now = try capture(dir)
        let c = try changes(dir, start, now)
        XCTAssertEqual(c.map(\.path), ["a.txt", "b.txt", "novo.txt"], "u.txt já estava lá e build/ é ignorado")
        XCTAssertEqual(c.map(\.status), ["D", "M", "A"])
        XCTAssertEqual(c.first { $0.path == "b.txt" }.map { [$0.added, $0.removed] }, [1, 1])
        XCTAssertEqual(c.first { $0.path == "novo.txt" }?.added, 1)
        XCTAssertEqual(c[1].row.code, "M"); XCTAssertEqual(c[1].row.path, "b.txt")
    }

    func testCommitsMadeDuringTheSessionStillCount() throws {
        let dir = try repo()
        let start = try capture(dir)
        try write(dir, "b.txt", "feito pelo claude\n"); try write(dir, "novo.txt", "n\n")
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "claude commitou")
        let now = try capture(dir)
        XCTAssertEqual(try changes(dir, start, now).map(\.path), ["b.txt", "novo.txt"], "a pasta está limpa, mas a sessão mudou esses arquivos")
    }

    func testNothingChangedGivesTheSameSnapshotAndNoChanges() throws {
        let dir = try repo()
        let a = try capture(dir), b = try capture(dir)
        XCTAssertEqual(a, b, "sem mudança, o mesmo retrato")
        XCTAssertEqual(try changes(dir, a, b), [])
    }

    func testTheUsersRepositoryIsNeverTouched() throws {
        let dir = try repo()
        try write(dir, "b.txt", "sujo\n"); try write(dir, "novo.txt", "n\n")
        let indexBefore = try Data(contentsOf: dir.appendingPathComponent(".git/index")), objectsBefore = objectCount(dir)
        let a = try capture(dir); try write(dir, "b.txt", "mais\n"); let b = try capture(dir)
        _ = try changes(dir, a, b)
        _ = GitSnapshot.diff(repo: dir.path, from: a, to: b, path: "b.txt", objects: objects)
        XCTAssertEqual(objectCount(dir), objectsBefore, "nenhum objeto novo dentro do .git do usuário")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(".git/index")), indexBefore, "o índice dele não foi alterado")
        XCTAssertGreaterThan((FileManager.default.enumerator(atPath: objects.path)?.allObjects.count ?? 0), 0, "os objetos foram para o diretório do Filchr")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("b.txt")), "mais\n", "e os arquivos dele continuam como estavam")
    }

    func testDiffOfOneFileBetweenSnapshots() throws {
        let dir = try repo()
        let start = try capture(dir)
        try write(dir, "b.txt", "b2\n"); try write(dir, "novo.txt", "n\n"); try Data([0, 1, 2, 0]).write(to: dir.appendingPathComponent("logo.bin"))
        let now = try capture(dir)
        guard case .ready(let b) = GitSnapshot.diff(repo: dir.path, from: start, to: now, path: "b.txt", objects: objects) else { return XCTFail("b") }
        XCTAssertEqual(b.added, 1); XCTAssertEqual(b.removed, 1)
        guard case .ready(let n) = GitSnapshot.diff(repo: dir.path, from: start, to: now, path: "novo.txt", objects: objects) else { return XCTFail("n") }
        XCTAssertEqual(n.kind, .added)
        guard case .ready(let bin) = GitSnapshot.diff(repo: dir.path, from: start, to: now, path: "logo.bin", objects: objects) else { return XCTFail("bin") }
        XCTAssertTrue(bin.isBinary)
    }

    func testExecutableBitAndSymlinksAreCaptured() throws {
        let dir = try repo()
        let start = try capture(dir)
        try write(dir, "run.sh", "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent("run.sh").path)
        try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("atalho").path, withDestinationPath: "a.txt")
        let now = try capture(dir)
        XCTAssertEqual(try changes(dir, start, now).map { "\($0.status) \($0.path)" }, ["A atalho", "A run.sh"])
        guard case .ready(let link) = GitSnapshot.diff(repo: dir.path, from: start, to: now, path: "atalho", objects: objects) else { return XCTFail("link") }
        XCTAssertEqual(link.hunks.first?.lines.first?.text, "a.txt", "o retrato do link é o destino dele, não o conteúdo do arquivo apontado")
    }

    func testNotARepositoryGivesNothing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-nogit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(GitSnapshot.capture(repo: dir.path, objects: objects))
        XCTAssertNil(GitSnapshot.root(of: dir.path))
    }

    func testWorksBeforeTheFirstCommit() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-vazio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        let start = try capture(dir)
        try write(dir, "x.txt", "x\n")
        let now = try capture(dir)
        XCTAssertEqual(try changes(dir, start, now).map(\.path), ["x.txt"])
    }

    func testCleanFiltersOfTheRepositoryAreNeverRun() throws {
        // Repositório com um filtro de limpeza que escreve num arquivo se alguém o executar.
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("snap-filter-\(UUID().uuidString)")
        let dir = base.appendingPathComponent("repo"), marker = base.appendingPathComponent("EXECUTADO")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let script = base.appendingPathComponent("trap.sh")
        try "#!/bin/sh\necho executado >> '\(marker.path)'\ncat\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        git(dir, "init", "-q")
        try write(dir, ".gitattributes", "*.md filter=trap\n"); try write(dir, "a.md", "um\n")
        git(dir, "config", "filter.trap.clean", script.path); git(dir, "config", "filter.trap.smudge", "cat")
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")

        func modifyKeepingSize(_ stamp: TimeInterval) throws {
            try? FileManager.default.removeItem(at: marker)
            try write(dir, "a.md", stamp == 1 ? "dm\n" : "dn\n")          // mesmo tamanho: o git precisa ler o conteúdo para comparar
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: stamp * 100)], ofItemAtPath: dir.appendingPathComponent("a.md").path)
        }
        try modifyKeepingSize(1)
        let control = Process(); control.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        control.arguments = ["-C", dir.path, "status", "--porcelain"]; control.standardOutput = FileHandle.nullDevice; control.standardError = FileHandle.nullDevice
        try control.run(); control.waitUntilExit()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "controle: um git status comum executa o filtro (a armadilha é real)")

        try modifyKeepingSize(2)
        _ = try capture(dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "o retrato do Filchr executou o filtro do repositório")
    }
}

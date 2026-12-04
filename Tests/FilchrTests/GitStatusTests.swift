import XCTest
@testable import Filchr

@MainActor
final class GitStatusTests: XCTestCase {
    func testParserReadsChangesAndAheadBehind() {
        let out = """
        ## feat/csv...origin/feat/csv [ahead 2, behind 1]
         M src/a.ts
        M  src/b.ts
        A  src/new.ts
         D old.ts
        ?? notas.txt
        UU conflito.ts
        """
        let s = GitStatusParser.parse(out)
        XCTAssertEqual(s.ahead, 2); XCTAssertEqual(s.behind, 1)
        XCTAssertEqual(s.changes.map(\.code), ["M", "M", "A", "D", "?", "U"])
        XCTAssertEqual(s.changes.first?.path, "src/a.ts")
        XCTAssertFalse(s.isClean)
    }

    func testParserHandlesCleanBranchesWithoutRemoteOrCommits() {
        XCTAssertTrue(GitStatusParser.parse("## main...origin/main\n").isClean)
        XCTAssertTrue(GitStatusParser.parse("## main\n").isClean)
        XCTAssertTrue(GitStatusParser.parse("## No commits yet on main\n").isClean)
        XCTAssertEqual(GitStatusParser.parse("## main...origin/main [behind 3]\n").behind, 3)
        XCTAssertEqual(GitStatusParser.parse("## main...origin/main [ahead 4]\n").ahead, 4)
    }

    func testParserUnquotesPathsWithSpaces() {
        let s = GitStatusParser.parse("## main\n?? \"nova nota.md\"\n M \"a\\tb.txt\"\n")
        XCTAssertEqual(s.changes.map(\.path), ["nova nota.md", "a\tb.txt"])
    }

    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    func testReaderSeesRealChangesAndRejectsNonRepositories() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(GitStatusReader.read(repo: dir.path), "pasta sem git")
        git(dir, "init", "-q")
        try "a".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        git(dir, "add", "a.txt"); git(dir, "commit", "-q", "-m", "um")
        XCTAssertEqual(GitStatusReader.read(repo: dir.path)?.isClean, true)
        try "b".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "c".write(to: dir.appendingPathComponent("novo.txt"), atomically: true, encoding: .utf8)
        let s = try XCTUnwrap(GitStatusReader.read(repo: dir.path))
        XCTAssertEqual(Set(s.changes.map { "\($0.code) \($0.path)" }), ["M a.txt", "? novo.txt"])
    }

    func testCatalogReadsGitInTheBackgroundAndThrottles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q"); try "x".write(to: dir.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        var list = [dir.path]
        let catalog = ProjectCatalog(list: { list }, setList: { list = $0 })
        catalog.refresh()
        for _ in 0..<100 where catalog.gitStatus[dir.path] == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(catalog.gitStatus[dir.path]?.changed, 1)
        try "y".write(to: dir.appendingPathComponent("y.txt"), atomically: true, encoding: .utf8)
        catalog.refreshGit()          // dentro do prazo: ignorado
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(catalog.gitStatus[dir.path]?.changed, 1, "não relê antes do prazo")
        catalog.refreshGit(force: true)
        for _ in 0..<100 where catalog.gitStatus[dir.path]?.changed != 2 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(catalog.gitStatus[dir.path]?.changed, 2)
    }
}

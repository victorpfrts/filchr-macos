import XCTest
@testable import Filchr

final class GitDiffTests: XCTestCase {
    // MARK: parser

    func testParsesHunksWithLineNumbersAndCounts() throws {
        let raw = """
        diff --git a/src/a.swift b/src/a.swift
        index 111..222 100644
        --- a/src/a.swift
        +++ b/src/a.swift
        @@ -10,4 +10,5 @@ struct A {
         keep
        -old
        +new
        +extra
         tail
        """
        let files = GitDiffParser.parse(raw)
        let f = try XCTUnwrap(files.first)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(f.path, "src/a.swift"); XCTAssertEqual(f.kind, .modified)
        XCTAssertEqual(f.added, 2); XCTAssertEqual(f.removed, 1)
        let lines = try XCTUnwrap(f.hunks.first).lines
        XCTAssertEqual(lines.map(\.kind), [.context, .removed, .added, .added, .context])
        XCTAssertEqual(lines.map(\.oldNumber), [10, 11, nil, nil, 12])
        XCTAssertEqual(lines.map(\.newNumber), [10, nil, 11, 12, 13])
        XCTAssertEqual(f.hunks.first?.header, "@@ -10,4 +10,5 @@ struct A {")
    }

    func testRemovedLineThatLooksLikeAHeaderStaysALine() throws {
        // "-- x" removida vira "--- x" no diff: não é o cabeçalho de outro arquivo.
        let raw = """
        diff --git a/q.sql b/q.sql
        --- a/q.sql
        +++ b/q.sql
        @@ -1,2 +1,2 @@
        --- comentario antigo
        +-- comentario novo
         select 1;
        """
        let f = try XCTUnwrap(GitDiffParser.parse(raw).first)
        XCTAssertEqual(f.hunks.first?.lines.map(\.text), ["-- comentario antigo", "-- comentario novo", "select 1;"])
        XCTAssertEqual(f.removed, 1); XCTAssertEqual(f.added, 1)
        XCTAssertEqual(f.path, "q.sql")
    }

    func testNewDeletedAndBinaryFiles() {
        let raw = """
        diff --git a/novo.txt b/novo.txt
        new file mode 100644
        --- /dev/null
        +++ b/novo.txt
        @@ -0,0 +1,2 @@
        +a
        +b
        diff --git a/velho.txt b/velho.txt
        deleted file mode 100644
        --- a/velho.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -x
        diff --git a/logo.png b/logo.png
        index 1..2 100644
        Binary files a/logo.png and b/logo.png differ
        """
        let f = GitDiffParser.parse(raw)
        XCTAssertEqual(f.map(\.path), ["novo.txt", "velho.txt", "logo.png"])
        XCTAssertEqual(f.map(\.kind), [.added, .deleted, .modified])
        XCTAssertEqual(f[0].added, 2); XCTAssertEqual(f[1].removed, 1)
        XCTAssertTrue(f[2].isBinary); XCTAssertTrue(f[2].hunks.isEmpty)
    }

    func testRenameAndModeOnlyChange() {
        let raw = """
        diff --git a/Git.swift b/GitStatus.swift
        similarity index 100%
        rename from Git.swift
        rename to GitStatus.swift
        diff --git a/run.sh b/run.sh
        old mode 100644
        new mode 100755
        """
        let f = GitDiffParser.parse(raw)
        XCTAssertEqual(f[0].kind, .renamed); XCTAssertEqual(f[0].oldPath, "Git.swift"); XCTAssertEqual(f[0].path, "GitStatus.swift")
        XCTAssertTrue(f[1].hasNoLines); XCTAssertEqual(f[1].path, "run.sh")
    }

    func testPathsWithSpacesAndQuotes() {
        let raw = "diff --git a/minha nota.md b/minha nota.md\n--- a/minha nota.md\t\n+++ b/minha nota.md\t\n@@ -1 +1 @@\n-a\n+b\n"
        XCTAssertEqual(GitDiffParser.parse(raw).first?.path, "minha nota.md")
        let quoted = "diff --git \"a/x\\ty.txt\" \"b/x\\ty.txt\"\n--- \"a/x\\ty.txt\"\n+++ \"b/x\\ty.txt\"\n@@ -1 +1 @@\n-a\n+b\n"
        XCTAssertEqual(GitDiffParser.parse(quoted).first?.path, "x\ty.txt")
        let octal = "diff --git \"a/caf\\303\\251.txt\" \"b/caf\\303\\251.txt\"\n--- \"a/caf\\303\\251.txt\"\n+++ \"b/caf\\303\\251.txt\"\n@@ -1 +1 @@\n-a\n+b\n"
        XCTAssertEqual(GitDiffParser.parse(octal).first?.path, "café.txt")
    }

    func testLimitsKeepTheTotalsButNotTheLines() throws {
        var raw = "diff --git a/big.txt b/big.txt\n--- a/big.txt\n+++ b/big.txt\n@@ -0,0 +1,10 @@\n"
        for i in 1...10 { raw += "+linha \(i)\n" }
        let f = try XCTUnwrap(GitDiffParser.parse(raw, maxLines: 4).first)
        XCTAssertEqual(f.added, 10, "o total conta tudo")
        XCTAssertEqual(f.hunks.first?.lines.count, 4)
        XCTAssertEqual(f.hiddenLines, 6)

        let long = "diff --git a/l.txt b/l.txt\n--- a/l.txt\n+++ b/l.txt\n@@ -0,0 +1 @@\n+" + String(repeating: "x", count: 50) + "\n"
        let cut = try XCTUnwrap(GitDiffParser.parse(long, maxLineLength: 10).first)
        XCTAssertEqual(cut.hunks.first?.lines.first?.text, String(repeating: "x", count: 10) + "…")
    }

    func testEmptyContextLinesAndNoNewlineMarker() throws {
        // Algumas ferramentas tiram o espaço de uma linha de contexto vazia; o marcador "\" não conta como linha.
        let raw = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,3 +1,3 @@\n a\n\n-b\n\\ No newline at end of file\n+c\n\\ No newline at end of file\n"
        let lines = try XCTUnwrap(GitDiffParser.parse(raw).first?.hunks.first?.lines)
        XCTAssertEqual(lines.map(\.kind), [.context, .context, .removed, .added])
        XCTAssertEqual(lines[1].text, "")
    }

    func testTrailingNewlineIsNotAnExtraContextLine() throws {
        // Contagem do cabeçalho maior que as linhas: a quebra final da saída não pode virar linha vazia.
        let raw = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,4 +1,4 @@\n a\n-b\n+c\n"
        XCTAssertEqual(try XCTUnwrap(GitDiffParser.parse(raw).first?.hunks.first?.lines.count), 3)
    }

    func testEmptyAndGarbageOutputGiveNoFiles() {
        XCTAssertTrue(GitDiffParser.parse("").isEmpty)
        XCTAssertTrue(GitDiffParser.parse("fatal: not a git repository\n").isEmpty)
    }

    func testNumstatParsesCountsAndBinaries() {
        let out = "12\t3\tsrc/a.swift\0-\t-\tlogo.png\0" + "0\t30\tvelho.swift\0"
        let s = GitNumstatParser.parse(out)
        XCTAssertEqual(s["src/a.swift"], FileStat(path: "src/a.swift", added: 12, removed: 3))
        XCTAssertTrue(s["logo.png"]?.isBinary ?? false)
        XCTAssertEqual(s["velho.swift"]?.removed, 30)
        XCTAssertTrue(GitNumstatParser.parse("").isEmpty)
    }

    // MARK: leitor (git de verdade, num repositório temporário)

    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testReaderGivesStatsAndDiffForTrackedUntrackedBinaryAndStaged() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        try "um\ndois\ntres\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try Data([0, 1, 2, 0]).write(to: dir.appendingPathComponent("b.bin"))
        git(dir, "add", "."); git(dir, "commit", "-q", "-m", "um")

        try "um\nDOIS\ntres\nquatro\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try Data([0, 9, 9, 0, 0]).write(to: dir.appendingPathComponent("b.bin"))
        try "novo\n".write(to: dir.appendingPathComponent("nova nota.md"), atomically: true, encoding: .utf8)
        try "staged\n".write(to: dir.appendingPathComponent("s.txt"), atomically: true, encoding: .utf8)
        git(dir, "add", "s.txt")

        let stats = try XCTUnwrap(GitDiffReader.stats(repo: dir.path))
        XCTAssertEqual(stats["a.txt"], FileStat(path: "a.txt", added: 2, removed: 1))
        XCTAssertTrue(stats["b.bin"]?.isBinary ?? false)
        XCTAssertEqual(stats["s.txt"]?.added, 1, "staged conta")
        XCTAssertNil(stats["nova nota.md"], "fora do git não está no numstat")

        guard case .ready(let a) = GitDiffReader.diff(repo: dir.path, path: "a.txt", untracked: false) else { return XCTFail("a.txt") }
        XCTAssertEqual(a.added, 2); XCTAssertEqual(a.removed, 1)
        XCTAssertEqual(a.hunks.first?.lines.first(where: { $0.kind == .removed })?.text, "dois")

        guard case .ready(let b) = GitDiffReader.diff(repo: dir.path, path: "b.bin", untracked: false) else { return XCTFail("b.bin") }
        XCTAssertTrue(b.isBinary)

        guard case .ready(let n) = GitDiffReader.diff(repo: dir.path, path: "nova nota.md", untracked: true) else { return XCTFail("nova") }
        XCTAssertEqual(n.kind, .added); XCTAssertEqual(n.added, 1); XCTAssertEqual(n.path, "nova nota.md")
    }

    func testReaderWorksBeforeTheFirstCommit() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        try "x\n".write(to: dir.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        git(dir, "add", "x.txt")
        XCTAssertEqual(GitDiffReader.baseRevision(repo: dir.path), GitDiffReader.emptyTree)
        XCTAssertEqual(GitDiffReader.stats(repo: dir.path)?["x.txt"]?.added, 1)
        guard case .ready(let d) = GitDiffReader.diff(repo: dir.path, path: "x.txt", untracked: false) else { return XCTFail("x.txt") }
        XCTAssertEqual(d.kind, .added)
    }

    func testReaderFailsCleanlyOutsideARepositoryAndNeverReadsOptionLikeNames() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(GitDiffReader.stats(repo: dir.path), "pasta sem git")
        if case .failed = GitDiffReader.diff(repo: dir.path, path: "a.txt", untracked: false) {} else { XCTFail("deveria falhar") }

        git(dir, "init", "-q")
        try "a\n".write(to: dir.appendingPathComponent("--output=pwned"), atomically: true, encoding: .utf8)
        guard case .ready(let d) = GitDiffReader.diff(repo: dir.path, path: "--output=pwned", untracked: true) else { return XCTFail("opção") }
        XCTAssertEqual(d.added, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("pwned").path), "o nome do arquivo nunca vira opção do git")
    }

    func testReaderCountsFilesInANewFolderAndRespectsGitignore() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        let sub = dir.appendingPathComponent("pasta")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        for n in ["a.txt", "b.txt", "c.log"] { try "x\n".write(to: sub.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        try "*.log\n".write(to: dir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitDiffReader.diff(repo: dir.path, path: "pasta/", untracked: true), .folder(files: 2, more: false))
    }

    func testReaderCutsHugeOutput() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        let big = String(repeating: "linha longa de teste\n", count: 4_000)
        try big.write(to: dir.appendingPathComponent("big.txt"), atomically: true, encoding: .utf8)
        let r = GitProcess.run(repo: dir.path, ["diff", "--no-index", "--", "/dev/null", "big.txt"], maxBytes: 10_000)
        XCTAssertEqual(r?.truncated, true)
    }
}

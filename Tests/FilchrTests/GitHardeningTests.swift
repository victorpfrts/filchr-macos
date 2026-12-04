import XCTest
@testable import Filchr

/// Abrir um repositório de terceiros não pode executar nada que esteja na configuração dele (`core.fsmonitor`, `textconv`).
final class GitHardeningTests: XCTestCase {
    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    /// Um repositório com arquivo alterado e duas armadilhas na configuração, ambas escrevem no `marker` se alguém as executar.
    private func trappedRepo() throws -> (repo: URL, marker: URL, cleanup: () -> Void) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("gh-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("repo"), marker = base.appendingPathComponent("EXECUTADO")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let script = base.appendingPathComponent("trap.sh")
        try "#!/bin/sh\necho executado >> '\(marker.path)'\ncat \"$1\" 2>/dev/null\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        git(repo, "init", "-q")
        try "um\n".write(to: repo.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "*.md diff=trap\n".write(to: repo.appendingPathComponent(".gitattributes"), atomically: true, encoding: .utf8)
        git(repo, "add", "."); git(repo, "commit", "-q", "-m", "um")
        try "um\ndois\n".write(to: repo.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        git(repo, "config", "core.fsmonitor", script.path)
        git(repo, "config", "diff.trap.textconv", script.path)
        return (repo, marker, { try? FileManager.default.removeItem(at: base) })
    }

    func testTheTrapsWorkWhenGitIsRunWithoutTheHardening() throws {
        // Confere que a armadilha é real: um `git diff` comum, sem as proteções, a executa. Sem isto os testes abaixo não provariam nada.
        let t = try trappedRepo(); defer { t.cleanup() }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", t.repo.path, "diff"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        XCTAssertTrue(FileManager.default.fileExists(atPath: t.marker.path), "a armadilha do textconv funciona num git diff comum")
    }

    func testStatusDoesNotRunTheRepositoryFsmonitor() throws {
        let t = try trappedRepo(); defer { t.cleanup() }
        XCTAssertNotNil(GitStatusReader.read(repo: t.repo.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.marker.path), "o git status do Filchr executou o fsmonitor do repositório")
    }

    func testStatsAndDiffDoNotRunTextconvOrFsmonitor() throws {
        let t = try trappedRepo(); defer { t.cleanup() }
        XCTAssertNotNil(GitDiffReader.stats(repo: t.repo.path))
        guard case .ready(let d) = GitDiffReader.diff(repo: t.repo.path, path: "a.md", untracked: false) else { return XCTFail("diff") }
        XCTAssertEqual(d.added, 1, "o diff continua certo, só que sem executar nada")
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.marker.path), "a leitura do diff executou um programa do repositório")
    }
}

/// O ponto único de execução do git não pode voltar a custar dezenas de milissegundos por chamada (o `waitUntilExit` custava ~55 ms cada).
final class GitProcessSpeedTests: XCTestCase {
    func testManyQuickGitCallsStayQuick() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", dir.path, "init", "-q"]
        try p.run(); p.waitUntilExit()
        let start = Date()
        for _ in 0..<20 { XCTAssertEqual(GitProcess.run(repo: dir.path, ["rev-parse", "--show-toplevel"], timeout: 3)?.status, 0) }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.9, "20 chamadas levaram \(Int(elapsed * 1000)) ms: voltou a esperar o término do processo em ciclos lentos?")
    }
}

import XCTest
@testable import Filchr

final class FileTreeTests: XCTestCase {
    private let paths = ["Package.swift", "Sources/Filchr/Domain/GitDiff.swift", "Sources/Filchr/Domain/GitStatus.swift", "Sources/Filchr/UI/DiffView.swift", "docs/adr/a.md", "docs/handoff.md", "README.md"]

    func testTreeOrdersFoldersFirstAndOnlyShowsOpenOnes() {
        let closed = FileTree.rows(paths: paths, expanded: [])
        XCTAssertEqual(closed.map(\.name), ["docs", "Sources", "Package.swift", "README.md"], "pastas primeiro; maiúsculas não mandam na ordem")
        let open = FileTree.rows(paths: paths, expanded: ["Sources", "Sources/Filchr", "Sources/Filchr/Domain"])
        XCTAssertEqual(open.map(\.name), ["docs", "Sources", "Filchr", "Domain", "GitDiff.swift", "GitStatus.swift", "UI", "Package.swift", "README.md"])
        XCTAssertEqual(open.map(\.depth), [0, 0, 1, 2, 3, 3, 2, 0, 0])
        XCTAssertTrue(open[1].isOpen); XCTAssertFalse(open[0].isOpen)
        XCTAssertEqual(open[4].path, "Sources/Filchr/Domain/GitDiff.swift"); XCTAssertFalse(open[4].isFolder)
    }

    func testChangedMarksFilesAndTheirFolders() {
        let rows = FileTree.rows(paths: paths, expanded: ["Sources", "Sources/Filchr", "Sources/Filchr/Domain"], changed: ["Sources/Filchr/Domain/GitDiff.swift", "README.md"])
        let by = Dictionary(uniqueKeysWithValues: rows.map { ($0.path, $0.hasChanges) })
        XCTAssertEqual(by["Sources"], true); XCTAssertEqual(by["Sources/Filchr/Domain"], true); XCTAssertEqual(by["Sources/Filchr/Domain/GitDiff.swift"], true)
        XCTAssertEqual(by["Sources/Filchr/Domain/GitStatus.swift"], false); XCTAssertEqual(by["docs"], false); XCTAssertEqual(by["README.md"], true)
    }

    func testChangesLiveInsideTheTreeWithStatusCountsAndStats() {
        let paths = ["apps/web/main.tsx", "apps/web/App.tsx", "apps/api/server.ts", "docs/README.md", "package.json"]
        let details = [
            "apps/web/main.tsx": DiffPresentation.Row(code: "M", path: "apps/web/main.tsx", added: 12, removed: 3, isBinary: false),
            "apps/api/server.ts": DiffPresentation.Row(code: "A", path: "apps/api/server.ts", added: 58, removed: 0, isBinary: false),
        ]
        let rows = FileTree.rows(paths: paths, expanded: ["apps", "apps/web"], changed: Set(details.keys), details: details)
        let apps = rows.first { $0.path == "apps" }!, web = rows.first { $0.path == "apps/web" }!
        XCTAssertEqual(apps.changeCount, 2, "a pasta conta as mudanças de dentro, mesmo as de pastas fechadas")
        XCTAssertEqual(web.changeCount, 1)
        let main = rows.first { $0.path == "apps/web/main.tsx" }!
        XCTAssertEqual(main.status, "M"); XCTAssertEqual(main.added, 12); XCTAssertEqual(main.removed, 3)
        XCTAssertNil(rows.first { $0.path == "apps/web/App.tsx" }!.status, "arquivo sem mudança não tem status")
        XCTAssertFalse(rows.contains { $0.path == "apps/api/server.ts" }, "pasta fechada não mostra os filhos")
    }

    func testOnlyChangesKeepsJustTheChangedFilesOpenedDownToThem() {
        let paths = ["apps/web/main.tsx", "apps/web/App.tsx", "apps/api/server.ts", "docs/README.md", "package.json"]
        let details = ["apps/web/main.tsx": DiffPresentation.Row(code: "M", path: "apps/web/main.tsx", added: 1, removed: 1, isBinary: false)]
        let rows = FileTree.rows(paths: paths, expanded: [], changed: Set(details.keys), details: details, onlyChanges: true)
        XCTAssertEqual(rows.map(\.path), ["apps", "apps/web", "apps/web/main.tsx"], "as pastas abrem sozinhas até o arquivo mudado")
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2])
    }

    func testANewFolderFromGitMarksEveryFileInsideIt() {
        let rows = FileTree.rows(paths: ["old/a.txt", "fresh/x.txt", "fresh/sub/y.txt"], expanded: ["fresh", "fresh/sub"], changed: ["fresh/"])
        XCTAssertEqual(rows.first { $0.path == "fresh" }?.changeCount, 2)
        XCTAssertEqual(rows.first { $0.path == "fresh/sub/y.txt" }?.status, "?", "pasta nova: os arquivos dentro são novos")
        XCTAssertNil(rows.first { $0.path == "old/a.txt" }?.status)
        XCTAssertEqual(FileTree.rows(paths: ["old/a.txt", "fresh/x.txt"], expanded: [], changed: ["fresh/"], onlyChanges: true).map(\.path), ["fresh", "fresh/x.txt"])
    }

    func testEmptyAndOddPaths() {
        XCTAssertTrue(FileTree.rows(paths: [], expanded: []).isEmpty)
        XCTAssertEqual(FileTree.rows(paths: ["", "a"], expanded: []).map(\.name), ["a"])
    }

    func testFuzzyRanksNamePrefixThenSubstringThenSubsequence() {
        let all = ["Sources/Filchr/UI/DiffView.swift", "Sources/Filchr/Domain/GitDiff.swift", "Tests/FilchrTests/GitDiffTests.swift", "docs/handoff.md", "Sources/Filchr/UI/FullscreenView.swift"]
        XCTAssertEqual(FuzzyMatch.rank(query: "diffview", paths: all).first, "Sources/Filchr/UI/DiffView.swift")
        XCTAssertEqual(FuzzyMatch.rank(query: "gitdiff", paths: all).first, "Sources/Filchr/Domain/GitDiff.swift", "o caminho mais curto ganha no empate")
        XCTAssertEqual(FuzzyMatch.rank(query: "fsv", paths: all), ["Sources/Filchr/UI/FullscreenView.swift"], "letras em ordem")
        XCTAssertTrue(FuzzyMatch.rank(query: "zzz", paths: all).isEmpty)
        XCTAssertEqual(FuzzyMatch.rank(query: "  ", paths: all, limit: 2).count, 2, "busca vazia mostra os primeiros")
        XCTAssertEqual(FuzzyMatch.rank(query: "HANDOFF", paths: all), ["docs/handoff.md"], "maiúsculas não importam")
    }

    // MARK: listagem

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func write(_ dir: URL, _ rel: String) throws {
        let url = dir.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }
    private func git(_ dir: URL, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    func testListInARepositoryShowsEverythingIgnoredToo() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        git(dir, "init", "-q")
        try write(dir, "src/a.swift"); try write(dir, "src/b.swift"); try write(dir, "build/out.o"); try write(dir, "novo.txt"); try write(dir, "nome com espaço.md")
        try write(dir, ".env"); try write(dir, "app.log"); try write(dir, "node_modules/x/y.js"); try write(dir, ".DS_Store")
        try "build/\n.env\n*.log\nnode_modules/\n.DS_Store\n".write(to: dir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        git(dir, "add", "src/a.swift")
        let l = ProjectFiles.list(root: dir.path)
        XCTAssertEqual(Set(l.paths), [".gitignore", "src/a.swift", "src/b.swift", "novo.txt", "nome com espaço.md", ".env", "app.log", "build/out.o"],
                       "os ignorados (.env, logs, a pasta build) aparecem; node_modules e .DS_Store continuam fora")
        XCTAssertFalse(l.truncated)
    }

    func testListOutsideARepositoryWalksAndSkipsGeneratedFolders() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        try write(dir, "a.txt"); try write(dir, "lib/b.txt"); try write(dir, "node_modules/x/y.js"); try write(dir, ".build/z.o"); try write(dir, ".DS_Store")
        XCTAssertEqual(ProjectFiles.list(root: dir.path).paths, ["a.txt", "lib/b.txt"])
    }
}

import XCTest
@testable import Filchr

final class ProjectFilterTests: XCTestCase {
    private let all = [Project(path: "/d/Acme/acme-app", branch: "feat/export-csv"), Project(path: "/d/Hoodie+/api", branch: "develop"), Project(path: "/d/notas")]

    func testEmptyQueryKeepsTheUsersOrder() { XCTAssertEqual(ProjectFilter.apply(all, query: "  ").map(\.name), ["acme-app", "api", "notas"]) }
    func testMatchesNameBranchAndPathWordsTogether() {
        XCTAssertEqual(ProjectFilter.apply(all, query: "ACME csv").map(\.name), ["acme-app"])
        XCTAssertEqual(ProjectFilter.apply(all, query: "develop").map(\.name), ["api"])
        XCTAssertEqual(ProjectFilter.apply(all, query: "hoodie api").map(\.name), ["api"])
        XCTAssertTrue(ProjectFilter.apply(all, query: "zzz").isEmpty)
    }
}

final class GitBranchTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testReadsBranchFromHead() throws {
        try "ref: refs/heads/feat/x\n".write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitBranch.read(repo: dir), "feat/x")
        XCTAssertEqual(Project.load(dir.path).branch, "feat/x")
    }
    func testDetachedHeadShowsShortHash() throws {
        try "0123456789abcdef\n".write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitBranch.read(repo: dir), "0123456")
    }
    func testFolderWithoutGitHasNoBranchButExists() throws {
        let plain = dir.appendingPathComponent("plain"); try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let p = Project.load(plain.path)
        XCTAssertNil(p.branch); XCTAssertTrue(p.exists)
        XCTAssertFalse(Project.load(dir.appendingPathComponent("sumiu").path).exists)
    }
    func testGitFileWithGitdirIsFollowed() throws {
        let wt = dir.appendingPathComponent("wt"); try FileManager.default.createDirectory(at: wt, withIntermediateDirectories: true)
        let real = dir.appendingPathComponent("real-gitdir"); try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try "ref: refs/heads/wt-branch\n".write(to: real.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        try "gitdir: \(real.path)\n".write(to: wt.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitBranch.read(repo: wt), "wt-branch")
    }
}

@MainActor
final class ProjectCatalogTests: XCTestCase {
    private var stored: [String] = []
    private func catalog(_ initial: [String] = []) -> ProjectCatalog {
        stored = initial
        return ProjectCatalog(list: { [unowned self] in stored }, setList: { [unowned self] in stored = $0 })
    }

    func testStartsEmptyAndNeverDiscoversAnything() { XCTAssertTrue(catalog().projects.isEmpty) }

    func testAddKeepsOrderIgnoresDuplicatesAndAcceptsAnyFolder() {
        let c = catalog(["/a/um"])
        c.add(["/a/dois", "/a/um", "/a/tres/"])
        XCTAssertEqual(stored, ["/a/um", "/a/dois", "/a/tres"])
        XCTAssertEqual(c.projects.map(\.name), ["um", "dois", "tres"])
        XCTAssertTrue(c.contains("/a/dois"))
    }

    func testRemoveOnlyDropsFromTheListNotFromDisk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-rm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = catalog([dir.path, "/a/b"])
        c.remove(dir.path)
        XCTAssertEqual(stored, ["/a/b"]); XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    func testMoveToTop() {
        let c = catalog(["/a/x", "/a/y", "/a/z"])
        c.moveToTop("/a/z"); XCTAssertEqual(stored, ["/a/z", "/a/x", "/a/y"])
        c.moveToTop("/a/z"); XCTAssertEqual(stored, ["/a/z", "/a/x", "/a/y"])
    }

    func testRefreshFillsBranchAndExistenceInBackground() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-rf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = catalog([dir.path, "/nao/existe"])
        let done = expectation(description: "refresh")
        let sub = c.$projects.dropFirst().sink { if $0.first?.branch != nil { done.fulfill() } }
        c.refresh()
        wait(for: [done], timeout: 3); sub.cancel()
        XCTAssertEqual(c.projects.map(\.exists), [true, false]); XCTAssertEqual(c.projects.first?.branch, "main")
    }
}

@MainActor
final class ProjectOpenerTests: XCTestCase {
    private final class StubLauncher: TerminalLauncher {
        var calls: [(String, LaunchMode)] = []
        var result: Result<Void, LaunchError> = .success(())
        func launch(path: String, mode: LaunchMode) async -> Result<Void, LaunchError> { calls.append((path, mode)); return result }
    }
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-opener-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    private func rig() -> (StubLauncher, ProjectOpener) {
        let l = StubLauncher()
        return (l, ProjectOpener(launcher: l))
    }

    func testClaudeModeOpensPlainClaudeWithoutTheChannelWarning() async {
        let (l, o) = rig()
        let r = await o.open(Project(path: dir.path), .claude)
        XCTAssertFalse(r.isError); XCTAssertTrue(r.text.contains("Claude aberto"))
        XCTAssertEqual(l.calls.first?.1, .claudePlain)
    }

    func testOpeningClaudeWithANoteSendsItAsTheFirstMessage() async {
        let (l, o) = rig()
        let r = await o.openClaude(Project(path: dir.path), prompt: "Nota do Filchr:\n\noi")
        XCTAssertFalse(r.isError); XCTAssertTrue(r.text.contains("com a nota"))
        XCTAssertEqual(l.calls.first?.1, .claudePrompt(binary: nil, prompt: "Nota do Filchr:\n\noi"))
        let gone = await o.openClaude(Project(path: dir.path + "/sumiu"), prompt: "x")
        XCTAssertTrue(gone.isError); XCTAssertEqual(l.calls.count, 1, "pasta que não existe não abre nada")
        let c = StubLauncher(); let withChannel = ProjectOpener(launcher: c, channelBinary: { "/app/Filchr" })
        _ = await withChannel.openClaude(Project(path: dir.path), prompt: "p")
        XCTAssertEqual(c.calls.first?.1, .claudePrompt(binary: "/app/Filchr", prompt: "p"))
    }

    func testChannelSettingOpensClaudeThroughTheAppBinary() async {
        let l = StubLauncher()
        let o = ProjectOpener(launcher: l, channelBinary: { "/app/Filchr" })
        _ = await o.open(Project(path: dir.path), .claude)
        XCTAssertEqual(l.calls.first?.1, .claude(binary: "/app/Filchr"))
        _ = await o.open(Project(path: dir.path), .shell)
        XCTAssertEqual(l.calls.last?.1, .shell, "o terminal vazio nunca usa o canal")
    }

    func testShellModeOpensAnEmptyTerminal() async {
        let (l, o) = rig()
        let r = await o.open(Project(path: dir.path), .shell)
        XCTAssertTrue(r.text.contains("terminal aberto")); XCTAssertEqual(l.calls.first?.1, .shell)
    }

    func testMissingFolderIsReportedWithoutLaunching() async {
        let (l, o) = rig()
        let r = await o.open(Project(path: dir.appendingPathComponent("sumiu").path), .claude)
        XCTAssertTrue(r.isError); XCTAssertTrue(l.calls.isEmpty)
    }

    func testLauncherFailuresBecomeReadableMessages() async {
        let (l, o) = rig()
        for (err, part) in [(LaunchError.openFailed, "não abriu"), (.terminalNotInstalled, "não está instalado"), (.cannotWriteScript, "preparar")] {
            l.result = .failure(err)
            let r = await o.open(Project(path: dir.path), .shell)
            XCTAssertTrue(r.isError && r.text.contains(part), "\(err): \(r.text)")
        }
    }
}

final class ProjectsPanelLayoutTests: XCTestCase {
    func testScrollsOnlyWhenTheListDoesNotFit() {
        let avail = ProjectsPanel.available(chips: false, status: false)
        XCTAssertLessThanOrEqual(8 * ProjectsMetrics.rowHeight, avail, "oito projetos (linhas de um texto só) cabem sem rolar")
        XCTAssertGreaterThan(10 * ProjectsMetrics.rowHeight, avail)
        XCTAssertEqual(ProjectsMetrics.rowHeight, ProjectsMetrics.subRowHeight, "o projeto e os arquivos sob ele têm a mesma altura")
        XCTAssertLessThan(ProjectsPanel.available(chips: true, status: true), avail, "a fileira de terminais e o aviso tiram espaço da lista")
    }
}

final class ProjectsListSettingsTests: XCTestCase {
    func testOldPinnedFoldersMigrateToTheCuratedList() throws {
        let d = try JSONDecoder().decode(LayoutSettings.self, from: #"{"projectsPinned": ["/a/b"], "projectsRoots": ["/x"]}"#.data(using: .utf8)!)
        XCTAssertEqual(d.projectsList, ["/a/b"])
    }
}

final class ProjectGroupTests: XCTestCase {
    private var root: URL!
    private func mkdir(_ rel: String, git: Bool = false) throws {
        let d = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: d.appendingPathComponent(git ? ".git" : "."), withIntermediateDirectories: true)
        if git { try "ref: refs/heads/main\n".write(to: d.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8) }
    }
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-grp-\(UUID().uuidString)")
        try mkdir("Acme/b-api", git: true); try mkdir("Acme/a-core", git: true); try mkdir("Acme/docs"); try mkdir("Acme/.oculta", git: true)
        try "x".write(to: root.appendingPathComponent("Acme/arquivo.txt"), atomically: true, encoding: .utf8)
        try mkdir("Solo", git: true); try mkdir("Vazia")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    private func path(_ rel: String) -> String { root.appendingPathComponent(rel).path }

    func testSubfoldersAreOneLevelSortedAndSkipHiddenAndFiles() {
        XCTAssertEqual(ProjectKind.subfolders(of: path("Acme")).map { ($0 as NSString).lastPathComponent }, ["a-core", "b-api", "docs"])
    }
    func testSuggestionGroupOnlyWhenNoGitAndReposInside() {
        XCTAssertTrue(ProjectKind.suggestsGroup(path("Acme")))
        XCTAssertFalse(ProjectKind.suggestsGroup(path("Solo")), "com .git é projeto")
        XCTAssertFalse(ProjectKind.suggestsGroup(path("Vazia")), "sem repos dentro é projeto")
    }
    func testLoadGroupFillsChildrenWithBranches() {
        let g = Project.load(path("Acme"), isGroup: true)
        XCTAssertEqual(g.children.map(\.name), ["a-core", "b-api", "docs"])
        XCTAssertEqual(g.children.map(\.branch), ["main", "main", nil])
        XCTAssertTrue(Project.load(path("Solo")).children.isEmpty)
    }
    func testFilterShowsOnlyMatchingChildrenOfAGroup() {
        let g = Project.load(path("Acme"), isGroup: true), solo = Project.load(path("Solo"))
        let r = ProjectFilter.apply([g, solo], query: "core")
        XCTAssertEqual(r.map(\.name), ["Acme"]); XCTAssertEqual(r.first?.children.map(\.name), ["a-core"])
        XCTAssertEqual(ProjectFilter.apply([g], query: "acme").first?.children.count, 3, "bate no grupo: mostra todos")
    }

    @MainActor func testCatalogKeepsKindAndClearsItOnRemove() {
        var list: [String] = [], groups: [String] = []
        let c = ProjectCatalog(list: { list }, setList: { list = $0 }, groups: { groups }, setGroups: { groups = $0 })
        c.add(path("Acme"), asGroup: true); c.add(path("Solo"))
        XCTAssertEqual(c.projects.map(\.isGroup), [true, false])
        c.setGroup(path("Solo"), true); XCTAssertEqual(c.projects.last?.isGroup, true)
        c.setGroup(path("Solo"), false); XCTAssertEqual(c.projects.last?.isGroup, false)
        c.remove(path("Acme")); XCTAssertEqual(groups, [])
        XCTAssertEqual(list, [path("Solo")])
    }

    func testOldSettingsDecodeWithoutGroups() throws {
        let d = try JSONDecoder().decode(LayoutSettings.self, from: #"{"projectsList": ["/a"]}"#.data(using: .utf8)!)
        XCTAssertTrue(d.projectsGroups.isEmpty)
        let r = try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode({ var s = LayoutSettings(); s.projectsGroups = ["/a"]; return s }()))
        XCTAssertEqual(r.projectsGroups, ["/a"])
    }
}

@MainActor
final class ProjectInferGroupsTests: XCTestCase {
    func testOnlyFoldersWithReposInsideBecomeGroupsAndExistingKindsStay() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-inf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for d in ["Mae/repo/.git", "Solo/.git", "Vazia", "Outra/r/.git"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        let p = { root.appendingPathComponent($0).path }
        var list = [p("Mae"), p("Solo"), p("Vazia"), p("Outra")], groups: [String] = []
        let c = ProjectCatalog(list: { list }, setList: { list = $0 }, groups: { groups }, setGroups: { groups = $0 })
        let done = expectation(description: "infer")
        c.inferGroups { done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(Set(groups), [p("Mae"), p("Outra")])
        XCTAssertEqual(c.projects.map(\.isGroup), [true, false, false, true])
    }
}

final class ProjectsChannelSettingTests: XCTestCase {
    func testDefaultsToOffAndSurvivesEncoding() throws {
        XCTAssertFalse(LayoutSettings().projectsClaudeChannel)
        var s = LayoutSettings(); s.projectsClaudeChannel = true
        XCTAssertTrue(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).projectsClaudeChannel)
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: #"{"listWidth": 500}"#.data(using: .utf8)!).projectsClaudeChannel)
    }
}

final class BranchDotTests: XCTestCase {
    func testOnlyWorkBranchesAreNotable() {
        for usual in ["master", "main", "develop", "dev", "trunk", "Master"] { XCTAssertNil(ProjectsMetrics.notableBranch(usual), usual) }
        XCTAssertEqual(ProjectsMetrics.notableBranch("enabler/1007-aplicacao-zod-maps"), "enabler/1007-aplicacao-zod-maps")
        XCTAssertNil(ProjectsMetrics.notableBranch(nil))
    }
}

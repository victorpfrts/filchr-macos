import XCTest
@testable import Filchr

@MainActor
final class DiffPresentationTests: XCTestCase {
    func testRowsJoinStatusAndStatsAndCutTheList() {
        let changes = [GitChange(code: "M", path: "src/a.swift"), GitChange(code: "?", path: "nota.md"),
                       GitChange(code: "M", path: "logo.png"), GitChange(code: "D", path: "x.txt")]
        let stats = ["src/a.swift": FileStat(path: "src/a.swift", added: 12, removed: 3),
                     "logo.png": FileStat(path: "logo.png", added: nil, removed: nil),
                     "x.txt": FileStat(path: "x.txt", added: 0, removed: 30)]
        let rows = DiffPresentation.rows(changes: changes, stats: stats)
        XCTAssertEqual(rows.map(DiffPresentation.countsText), ["+12 −3", "novo", "binário", "+0 −30"])
        XCTAssertEqual(rows[0].directory, "src/"); XCTAssertEqual(rows[0].name, "a.swift"); XCTAssertEqual(rows[1].directory, "")
        XCTAssertTrue(rows[1].untracked)
        XCTAssertEqual(DiffPresentation.summary(count: 4, rows: rows), "4 arquivos · +12 −33")
        XCTAssertEqual(DiffPresentation.summary(count: 1, rows: [rows[1]]), "1 arquivo")
        XCTAssertEqual(DiffPresentation.rows(changes: changes, stats: nil, limit: 2).count, 2)
        XCTAssertEqual(DiffPresentation.rows(changes: [changes[0]], stats: nil).map(DiffPresentation.countsText), [""], "sem numstat ainda: sem contagem, sem 'novo'")
        XCTAssertNil(DiffPresentation.listCut(shown: 4, total: 4))
        XCTAssertEqual(DiffPresentation.listCut(shown: 500, total: 1842), "Mostrando 500 de 1.842 mudanças")
    }

    func testFolderRowsAreNotTreatedAsFiles() {
        let rows = DiffPresentation.rows(changes: [GitChange(code: "?", path: "node_modules/"), GitChange(code: "?", path: "src/novo/")], stats: nil)
        XCTAssertEqual(rows.map(\.name), ["node_modules/", "novo/"])
        XCTAssertEqual(rows.map(\.directory), ["", "src/"])
        XCTAssertEqual(rows.map(DiffPresentation.countsText), ["pasta", "pasta"])
        XCTAssertTrue(rows[0].isFolder)
    }

    func testNoticesForSpecialDiffs() {
        XCTAssertNotNil(DiffPresentation.notice(for: FileDiff(path: "a.png", isBinary: true)))
        XCTAssertEqual(DiffPresentation.notice(for: FileDiff(path: "b", oldPath: "a", kind: .renamed)), "Renomeado, sem alterações de conteúdo.")
        XCTAssertEqual(DiffPresentation.notice(for: FileDiff(path: "run.sh")), "Sem alterações de conteúdo (só o modo do arquivo mudou).")
        XCTAssertEqual(DiffPresentation.notice(for: FileDiff(path: "novo", kind: .added)), "Arquivo novo e vazio.")
        var big = FileDiff(path: "big", hunks: [DiffHunk(header: "@@", lines: [DiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: "x")])])
        XCTAssertNil(DiffPresentation.notice(for: big))
        big.hiddenLines = 10_480
        XCTAssertEqual(DiffPresentation.notice(for: big), "Mostrando as primeiras 2.000 linhas; mais 10.480 não exibidas.")
        XCTAssertEqual(DiffPresentation.title(for: FileDiff(path: "B.swift", oldPath: "A.swift", kind: .renamed)), "A.swift → B.swift")
    }

    func testStoreLoadsDiffAndDropsStaleReads() async throws {
        let slow = DiffTarget(repo: "/r", path: "slow.txt", untracked: false)
        let fast = DiffTarget(repo: "/r", path: "fast.txt", untracked: false)
        let store = ChangesStore(statsReader: { _ in ["a": FileStat(path: "a", added: 1, removed: 0)] },
                                 diffReader: { t in
            if t.path == "slow.txt" { Thread.sleep(forTimeInterval: 0.3) }
            return .ready(FileDiff(path: t.path))
        })
        store.openDiff(slow); XCTAssertEqual(store.diff, .loading)
        store.openDiff(fast)          // abriu outro antes de o primeiro chegar
        for _ in 0..<100 where store.diff == .loading { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.diff, .ready(FileDiff(path: "fast.txt")))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(store.diff, .ready(FileDiff(path: "fast.txt")), "a leitura lenta e velha não sobrescreve a nova")
        store.closeDiff(); XCTAssertEqual(store.diff, .idle); XCTAssertNil(store.target)

        store.loadStats(repo: "/r")
        for _ in 0..<100 where store.stats["/r"] == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.stats["/r"]?["a"]?.added, 1)
    }

    func testStoreKeepsLastGoodStatsWhenReadFails() async throws {
        var ok = true
        let box = NSLock()
        let store = ChangesStore(statsReader: { _ in box.lock(); defer { box.unlock() }; return ok ? ["a": FileStat(path: "a", added: 2, removed: 1)] : nil },
                                 diffReader: { _ in .tooLarge })
        store.loadStats(repo: "/r")
        for _ in 0..<100 where store.stats["/r"] == nil { try await Task.sleep(for: .milliseconds(20)) }
        box.lock(); ok = false; box.unlock()
        store.loadStats(repo: "/r"); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.stats["/r"]?["a"]?.added, 2)
        store.openDiff(DiffTarget(repo: "/r", path: "x", untracked: false))
        for _ in 0..<100 where store.diff == .loading { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.diff, .tooLarge)
    }
}

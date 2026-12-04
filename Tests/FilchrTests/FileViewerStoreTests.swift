import XCTest
@testable import Filchr

/// Disco de mentira: o loader e o writer injetados trabalham sobre este dicionário.
private final class FakeDisk: @unchecked Sendable, FileWriting {
    private let lock = NSLock()
    private var files: [String: String] = [:]
    private var version = 0
    var failWrites: String?
    var writes = 0

    func set(_ path: String, _ text: String?) { lock.lock(); files[path] = text; version += 1; lock.unlock() }
    func get(_ path: String) -> String? { lock.lock(); defer { lock.unlock() }; return files[path] }
    func mark(_ path: String) -> FileMark? {
        lock.lock(); defer { lock.unlock() }
        guard let t = files[path] else { return nil }
        return FileMark(modified: Date(timeIntervalSince1970: Double(version)), size: t.utf8.count, digest: FileMark.digest(of: Data(t.utf8)))
    }
    func load(_ t: FileTarget, readOnly: Bool) -> FileLoad {
        guard let text = get(t.relative) else { return .blocked(.missing) }
        return .text(FileContent(url: URL(fileURLWithPath: "/p/" + t.relative), text: text, mark: mark(t.relative)!, crlf: false, bom: false, readOnlyReason: readOnly ? "Somente leitura aqui." : nil))
    }
    func write(text: String, root: String, relative: String, expecting: FileMark, crlf: Bool, bom: Bool, overwrite: Bool) -> WriteResult {
        lock.lock(); writes += 1; lock.unlock()
        if let f = failWrites { return .failed(f) }
        if !overwrite {
            guard let now = mark(relative) else { return .conflict(diskMissing: true) }
            if now.digest != expecting.digest { return .conflict(diskMissing: false) }
        }
        set(relative, text)
        return .saved(mark(relative)!)
    }
}

@MainActor
final class FileViewerStoreTests: XCTestCase {
    private let a = FileTarget(root: "/p", relative: "a.md"), b = FileTarget(root: "/p", relative: "b.md")

    private func make(_ disk: FakeDisk) -> FileViewerStore {
        FileViewerStore(loader: { disk.load($0, readOnly: $1) }, writer: disk, markReader: { _ in disk.mark("a.md") })
    }
    private func settle(_ s: FileViewerStore, until: @MainActor () -> Bool) async {
        for _ in 0..<150 where !until() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testOpensEditableAndTracksChanges() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n")
        let s = make(disk)
        s.open(a); XCTAssertEqual(s.state, .loading)
        await settle(s) { s.state == .loaded }
        XCTAssertEqual(s.text, "um\n"); XCTAssertTrue(s.canEdit); XCTAssertFalse(s.isDirty)
        s.edit("um\ndois\n"); XCTAssertTrue(s.isDirty)
        s.edit("um\n"); XCTAssertFalse(s.isDirty, "voltar ao texto original tira o ●")
    }

    func testSaveWritesAndClearsDirty() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.edit("novo\n"); s.save()
        await settle(s) { s.banner == .saved }
        XCTAssertEqual(disk.get("a.md"), "novo\n"); XCTAssertFalse(s.isDirty); XCTAssertEqual(s.banner, .saved)
        s.edit("novo 2\n"); XCTAssertNil(s.banner, "digitar de novo some com o aviso de salvo")
        s.save(); await settle(s) { s.banner == .saved }
        XCTAssertEqual(disk.get("a.md"), "novo 2\n", "a marca foi renovada: o segundo salvar não conflita")
    }

    func testNothingToSaveDoesNotWrite() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.save(); try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(disk.writes, 0)
    }

    func testConflictWhenTheDiskChangedThenOverwriteNeedsConfirmation() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.edit("meu\n")
        disk.set("a.md", "do claude\n")
        s.save(); await settle(s) { s.banner != nil }
        XCTAssertEqual(s.banner, .conflict(diskMissing: false))
        XCTAssertEqual(disk.get("a.md"), "do claude\n", "nada foi gravado")
        XCTAssertEqual(s.text, "meu\n", "o seu texto continua na tela")
        s.askOverwrite(); XCTAssertEqual(s.banner, .confirmOverwrite)
        s.cancelOverwrite(); XCTAssertEqual(s.banner, .conflict(diskMissing: false))
        s.askOverwrite(); s.save(overwrite: true)
        await settle(s) { s.banner == .saved }
        XCTAssertEqual(disk.get("a.md"), "meu\n")
    }

    func testComparisonShowsDiskAgainstMyText() async {
        let disk = FakeDisk(); disk.set("a.md", "um\ndois\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.edit("um\nmeu\n")
        disk.set("a.md", "um\ndo claude\n")
        s.showComparison(); XCTAssertEqual(s.comparison, .loading)
        await settle(s) { s.comparison != .loading }
        guard case .ready(let f)? = s.comparison else { return XCTFail("deveria comparar") }
        let removed = f.hunks.flatMap(\.lines).filter { $0.kind == .removed }.map(\.text), added = f.hunks.flatMap(\.lines).filter { $0.kind == .added }.map(\.text)
        XCTAssertEqual(removed, ["do claude"], "o que está no disco e você não tem"); XCTAssertEqual(added, ["meu"], "o seu texto")
        s.hideComparison(); XCTAssertNil(s.comparison)
        disk.set("a.md", nil); s.showComparison()
        await settle(s) { s.comparison != .loading }
        XCTAssertEqual(s.comparison, .unavailable("O arquivo não existe mais no disco."))
    }

    func testSaveFailureKeepsTheText() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n"); disk.failWrites = "Operation not permitted"
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.edit("x\n"); s.save(); await settle(s) { s.banner != nil }
        XCTAssertEqual(s.banner, .saveFailed("Operation not permitted")); XCTAssertTrue(s.isDirty); XCTAssertEqual(s.text, "x\n")
    }

    func testLeavingWithChangesAsksAndEachAnswerWorks() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n"); disk.set("b.md", "bê\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.edit("alterado\n")
        s.requestOpen(b); XCTAssertEqual(s.banner, .confirmLeave); XCTAssertEqual(s.target, a, "ainda no arquivo antigo")
        s.resolveLeave(.keepEditing); XCTAssertNil(s.banner); XCTAssertEqual(s.text, "alterado\n")
        s.requestOpen(b); s.resolveLeave(.discard)
        await settle(s) { s.target == b && s.state == .loaded }
        XCTAssertEqual(s.text, "bê\n"); XCTAssertEqual(disk.get("a.md"), "um\n", "descartar não grava")
        s.edit("b novo\n"); s.requestClose(); XCTAssertEqual(s.banner, .confirmLeave)
        s.resolveLeave(.save)
        await settle(s) { s.state == .idle }
        XCTAssertEqual(disk.get("b.md"), "b novo\n"); XCTAssertEqual(s.state, .idle)
    }

    func testLeavingWithoutChangesDoesNotAsk() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n"); disk.set("b.md", "bê\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        s.requestOpen(b); XCTAssertNil(s.banner)
        await settle(s) { s.target == b && s.state == .loaded }
        s.requestClose(); XCTAssertEqual(s.state, .idle)
    }

    func testReadOnlyOpenCannotEdit() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n")
        let s = make(disk); s.open(a, readOnly: true); await settle(s) { s.state == .loaded }
        XCTAssertFalse(s.canEdit); XCTAssertEqual(s.readOnlyReason, "Somente leitura aqui.")
        s.edit("x"); XCTAssertEqual(s.text, "um\n", "texto travado não muda")
    }

    func testBlockedFileShowsTheReason() async {
        let disk = FakeDisk()
        let s = make(disk); s.open(a); await settle(s) { s.state != .loading }
        XCTAssertEqual(s.state, .blocked(.missing)); XCTAssertFalse(s.canEdit)
    }

    func testExternalChangeReloadsWhenCleanAndWarnsWhenDirty() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n")
        let s = make(disk); s.open(a); await settle(s) { s.state == .loaded }
        disk.set("a.md", "do claude\n")
        await s.checkExternal()
        await settle(s) { s.banner == .reloaded }
        XCTAssertEqual(s.text, "do claude\n"); XCTAssertEqual(s.banner, .reloaded)

        s.edit("meu\n")
        disk.set("a.md", "de novo\n")
        await s.checkExternal()
        XCTAssertEqual(s.banner, .conflict(diskMissing: false)); XCTAssertEqual(s.text, "meu\n", "com alterações suas, nada é recarregado")

        let gone = FakeDisk(); gone.set("a.md", "x\n")
        let s2 = FileViewerStore(loader: { gone.load($0, readOnly: $1) }, writer: gone, markReader: { _ in gone.mark("a.md") })
        s2.open(a); await settle(s2) { s2.state == .loaded }
        s2.edit("y\n"); gone.set("a.md", nil)
        await s2.checkExternal(); XCTAssertEqual(s2.banner, .conflict(diskMissing: true))
    }

    func testOnlyTheLatestOpenWins() async {
        let disk = FakeDisk(); disk.set("a.md", "um\n"); disk.set("b.md", "bê\n")
        let s = make(disk); s.open(a); s.open(b)
        await settle(s) { s.state == .loaded }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(s.target, b); XCTAssertEqual(s.text, "bê\n")
    }
}

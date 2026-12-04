import XCTest
@testable import Filchr

@MainActor
final class NoteStoreTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    private func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-notes-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }
    private func store(_ dir: URL, policy: NotesPolicy = .standard) -> NoteStore {
        NoteStore(dir: dir, policy: policy, now: { [unowned self] in self.clock })
    }

    func testNewNoteGetsTheDefaultExpiry() throws {
        let s = store(try tempDir())
        let n = s.create(text: "Ligar para o contador")
        XCTAssertEqual(n.expiresAt, clock.addingTimeInterval(7 * day))
        XCTAssertFalse(n.pinned)
        XCTAssertNil(n.origin)
    }

    func testDefaultExpiryNeverMeansNoExpiry() throws {
        let s = store(try tempDir(), policy: NotesPolicy(defaultExpiry: nil, trashRetention: 7 * day))
        XCTAssertNil(s.create(text: "x").expiresAt)
    }

    func testPinningRemovesTheExpiryAndUnpinningGivesTheFullDefaultBack() throws {
        let s = store(try tempDir()), n = s.create(text: "x")
        s.setPinned(n.id, true)
        XCTAssertNil(s.note(n.id)?.expiresAt)
        clock = clock.addingTimeInterval(3 * day)
        s.setPinned(n.id, false)
        XCTAssertEqual(s.note(n.id)?.expiresAt, clock.addingTimeInterval(7 * day), "o prazo conta a partir de desafixar")
    }

    func testPinnedNotesSortFirstThenMostRecent() throws {
        let s = store(try tempDir())
        let a = s.create(text: "a"); clock = clock.addingTimeInterval(10)
        let b = s.create(text: "b"); clock = clock.addingTimeInterval(10)
        let c = s.create(text: "c"); s.setPinned(a.id, true)
        XCTAssertEqual(s.active.map(\.text), ["a", "c", "b"])
        _ = b; _ = c
    }

    func testExpiredNoteGoesToTheTrashFirstAndIsPurgedLater() throws {
        let s = store(try tempDir()), n = s.create(text: "temporária")
        clock = clock.addingTimeInterval(7 * day + 1)
        XCTAssertEqual(s.sweep(), NotesSweep(expired: 1, purged: 0))
        XCTAssertTrue(s.note(n.id)?.isTrashed == true, "exclusão em duas etapas: primeiro a lixeira")
        XCTAssertEqual(s.trashed.map(\.id), [n.id])
        XCTAssertTrue(s.active.isEmpty)
        clock = clock.addingTimeInterval(7 * day)
        XCTAssertEqual(s.sweep(), NotesSweep(expired: 0, purged: 1))
        XCTAssertNil(s.note(n.id))
    }

    func testSweepIsIdempotentAndNeverTouchesPinnedNotes() throws {
        let s = store(try tempDir()), keep = s.create(text: "fixa", pinned: true), gone = s.create(text: "vai")
        clock = clock.addingTimeInterval(30 * day)
        let first = s.sweep()
        XCTAssertEqual(first.expired, 1)
        XCTAssertTrue(s.sweep().isEmpty, "repetir não muda nada")
        XCTAssertNotNil(s.note(keep.id)); XCTAssertFalse(s.note(keep.id)!.isTrashed)
        XCTAssertTrue(s.note(gone.id)!.isTrashed)
    }

    func testRestoreBringsTheNoteBackWithAFullExpiry() throws {
        let s = store(try tempDir()), n = s.create(text: "x")
        s.trash(n.id); clock = clock.addingTimeInterval(2 * day); s.restore(n.id)
        XCTAssertFalse(s.note(n.id)!.isTrashed)
        XCTAssertEqual(s.note(n.id)?.expiresAt, clock.addingTimeInterval(7 * day))
    }

    func testNotesSurviveARestartAndUnreadableFilesAreIgnored() throws {
        let dir = try tempDir()
        let first = store(dir); let n = first.create(text: "persiste\nsegunda linha", origin: "Claude Code")
        try "isto não é json".write(to: dir.appendingPathComponent("lixo.json"), atomically: true, encoding: .utf8)
        let second = store(dir)
        XCTAssertEqual(second.notes.count, 1)
        XCTAssertEqual(second.note(n.id)?.text, "persiste\nsegunda linha")
        XCTAssertEqual(second.note(n.id)?.origin, "Claude Code")
    }

    func testAgentDuplicateWithinTheWindowReturnsTheSameNote() throws {
        let s = store(try tempDir())
        let a = s.createFromAgent(text: "Rodar migração", origin: "Claude Code")
        clock = clock.addingTimeInterval(30)
        let b = s.createFromAgent(text: "Rodar migração", origin: "Claude Code")
        XCTAssertFalse(a.wasDuplicate); XCTAssertTrue(b.wasDuplicate)
        XCTAssertEqual(a.note.id, b.note.id)
        XCTAssertEqual(s.notes.count, 1)
        clock = clock.addingTimeInterval(200)
        XCTAssertFalse(s.createFromAgent(text: "Rodar migração", origin: "Claude Code").wasDuplicate, "fora da janela é outra nota")
        XCTAssertFalse(s.createFromAgent(text: "Rodar migração", origin: "Codex").wasDuplicate, "outro agente é outra nota")
    }

    func testTitleAndPreview() {
        let n = Note(id: "1", text: "\n  Título aqui \n\nsegunda\nterceira", createdAt: .now, updatedAt: .now)
        XCTAssertEqual(n.title, "Título aqui")
        XCTAssertEqual(n.preview, "segunda")
        XCTAssertEqual(Note(id: "2", text: "  \n ", createdAt: .now, updatedAt: .now).title, "Nota vazia")
    }

    func testExpiringSoonOnlyListsUnpinnedNotesDueWithinTheWindow() throws {
        let s = store(try tempDir())
        let near = s.create(text: "perto"); _ = s.create(text: "longe"); let pin = s.create(text: "fixa", pinned: true)
        s.setExpiry(near.id, in: 3_600)
        XCTAssertEqual(s.expiringSoon().map(\.id), [near.id])
        XCTAssertFalse(s.expiringSoon().contains { $0.id == pin.id })
    }

    func testSettingsMapToThePolicyAndOldSettingsFilesStillDecode() throws {
        var st = LayoutSettings(); st.notesDefaultExpiryDays = 0; st.notesTrashDays = 30
        XCTAssertNil(NotesPolicy(st).defaultExpiry)
        XCTAssertEqual(NotesPolicy(st).trashRetention, 30 * day)
        let old = #"{"listWidth": 500}"#.data(using: .utf8)!      // arquivo salvo antes de existirem as notas
        let decoded = try JSONDecoder().decode(LayoutSettings.self, from: old)
        XCTAssertEqual(decoded.listWidth, 500); XCTAssertEqual(decoded.notesDefaultExpiryDays, 7); XCTAssertTrue(decoded.notesEnabled)
        var bad = LayoutSettings(); bad.notesDefaultExpiryDays = 5
        XCTAssertEqual(bad.clamped().notesDefaultExpiryDays, 7, "valor fora das opções volta ao padrão")
    }
}

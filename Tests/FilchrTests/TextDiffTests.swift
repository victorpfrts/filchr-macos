import XCTest
@testable import Filchr

final class TextDiffTests: XCTestCase {
    func testFindsChangedAddedAndRemovedLinesWithNumbers() throws {
        let old = "a\nb\nc\nd\n", new = "a\nB\nc\nd\ne\n"
        let f = try XCTUnwrap(TextDiff.fileDiff(old: old, new: new, path: "x.md"))
        XCTAssertEqual(f.removed, 1); XCTAssertEqual(f.added, 2)
        let lines = try XCTUnwrap(f.hunks.first).lines
        XCTAssertEqual(lines.map(\.kind), [.context, .removed, .added, .context, .context, .added])
        XCTAssertEqual(lines.map(\.text), ["a", "b", "B", "c", "d", "e"])
        XCTAssertEqual(lines[1].oldNumber, 2); XCTAssertNil(lines[1].newNumber)
        XCTAssertEqual(lines[2].newNumber, 2); XCTAssertNil(lines[2].oldNumber)
        XCTAssertEqual(f.hunks.first?.header, "@@ -1,4 +1,5 @@")
    }

    func testIdenticalTextsHaveNoHunks() throws {
        let f = try XCTUnwrap(TextDiff.fileDiff(old: "a\nb\n", new: "a\nb\n", path: "x"))
        XCTAssertTrue(f.hunks.isEmpty); XCTAssertEqual(f.added + f.removed, 0)
    }

    func testDistantChangesBecomeSeparateHunksWithContext() throws {
        let old = (1...30).map { "l\($0)" }.joined(separator: "\n") + "\n"
        var new = (1...30).map { "l\($0)" }
        new[1] = "dois"; new[27] = "vinte e oito"
        let f = try XCTUnwrap(TextDiff.fileDiff(old: old, new: new.joined(separator: "\n") + "\n", path: "x", context: 2))
        XCTAssertEqual(f.hunks.count, 2)
        XCTAssertEqual(f.hunks[0].lines.first?.text, "l1"); XCTAssertEqual(f.hunks[0].lines.last?.text, "l4", "duas linhas de contexto depois da última alteração")
    }

    func testEmptyOldAndHugeInput() throws {
        let f = try XCTUnwrap(TextDiff.fileDiff(old: "", new: "novo\n", path: "x"))
        XCTAssertEqual(f.added, 1); XCTAssertEqual(f.removed, 0)
        let huge = String(repeating: "x\n", count: TextDiff.maxLines + 1)
        XCTAssertNil(TextDiff.fileDiff(old: huge, new: "a\n", path: "x"))
    }
}

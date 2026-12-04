import XCTest
@testable import Filchr

/// As regras de aparência da árvore de arquivos do app: uma marca de git só, o "ruído" de build apagado e o ícone pelo tipo.
final class FileTreeStyleTests: XCTestCase {
    func testUntrackedReadsAsNewLikeAnAddedFile() {
        XCTAssertEqual(FileTreeStyle.statusLetter("?"), "A", "o que o git ainda não segue aparece como novo (A), não como N")
        XCTAssertEqual(FileTreeStyle.statusLetter("M"), "M")
        XCTAssertEqual(FileTreeStyle.statusLetter(nil), "")
    }

    func testBuildOutputAndDependenciesAreNoise() {
        for name in ["node_modules", "dist", ".build", ".DS_Store", "DerivedData"] { XCTAssertTrue(FileTreeStyle.isNoise(name), name) }
        for name in ["lib", "Sources", "brasil.js", "README.md", "distribution"] { XCTAssertFalse(FileTreeStyle.isNoise(name), name) }
    }

    func testIconFollowsTheFileType() {
        XCTAssertEqual(FileTreeStyle.icon(for: "Theme.swift").symbol, "swift")
        XCTAssertEqual(FileTreeStyle.icon(for: "brasil.js").symbol, "curlybraces")
        XCTAssertEqual(FileTreeStyle.icon(for: "package.json").symbol, "curlybraces.square")
        XCTAssertEqual(FileTreeStyle.icon(for: "README.MD").symbol, "doc.text", "a extensão não liga para maiúsculas")
        XCTAssertEqual(FileTreeStyle.icon(for: "Makefile").symbol, "doc", "sem tipo conhecido: o documento cinza")
    }
}

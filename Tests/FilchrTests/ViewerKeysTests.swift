import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class ViewerKeysTests: XCTestCase {
    private func act(_ key: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String?, term: Bool = false, viewer: ViewerScope = .none, viewerFocused: Bool = false,
                     field: Bool = false, quick: Bool = false, full: Bool = true) -> FullscreenAction {
        FullscreenKeys.action(keyCode: key, mods: mods, chars: chars, terminalFocused: term, fullscreen: full, fieldFocused: field,
                              viewer: viewer, viewerFocused: viewerFocused, quickOpenOpen: quick)
    }

    func testSaveAndFindOnlyBelongToAnOpenFile() {
        XCTAssertEqual(act(1, .command, "s", viewer: .file), .saveFile)
        XCTAssertEqual(act(1, .command, "s", viewer: .none), .none, "sem arquivo aberto o ⌘S não é do Filchr")
        XCTAssertEqual(act(1, .command, "s", viewer: .diff), .none, "o diff não grava")
        XCTAssertEqual(act(1, .command, "s", viewer: .file, full: false), .saveFile, "na pílula, com um arquivo aberto, também salva")
        XCTAssertEqual(act(1, .command, "s", viewer: .none, full: false), .none)
        XCTAssertEqual(act(3, .command, "f", viewer: .file), .findInFile)
        XCTAssertEqual(act(3, .command, "f", viewer: .none), .openFind, "sem arquivo, o ⌘F segue buscando no terminal")
        XCTAssertEqual(act(3, .command, "f", viewer: .diff), .openFind)
    }

    func testQuickOpenAndChangesShortcuts() {
        XCTAssertEqual(act(35, .command, "p"), .openQuickOpen)
        XCTAssertEqual(act(35, .command, "p", term: true), .openQuickOpen, "vale com o foco no terminal")
        XCTAssertEqual(act(2, [.command, .shift], "d"), .showChanges)
        XCTAssertEqual(act(35, .command, "p", full: false), .none, "só na tela cheia")
        XCTAssertEqual(act(3, [.command, .shift], "f"), .none, "não há mais sair da tela cheia por atalho: a janela fecha com ⇧⌘W")
    }

    func testQuickOpenIsModal() {
        XCTAssertEqual(act(53, [], nil, quick: true), .closeQuickOpen)
        XCTAssertEqual(act(35, .command, "p", quick: true), .closeQuickOpen)
        XCTAssertEqual(act(1, .command, "s", viewer: .file, quick: true), .none, "o resto é do campo de busca")
        XCTAssertEqual(act(40, .command, "k", quick: true), .none)
    }

    func testEscapeClosesTheViewerOnlyWhereItShould() {
        XCTAssertEqual(act(53, [], nil, viewer: .file, viewerFocused: true, field: true), .closeViewer, "digitando no arquivo, o Esc volta ao terminal")
        XCTAssertEqual(act(53, [], nil, viewer: .diff), .closeViewer)
        XCTAssertEqual(act(53, [], nil, viewer: .file, field: true), .blurField, "no campo de busca de projetos, o Esc só larga o campo")
        XCTAssertEqual(act(53, [], nil, term: true, viewer: .file), .none, "dentro do terminal o Esc é do programa")
        XCTAssertEqual(act(53, [], nil, viewer: .none), .none, "sem nada aberto, o Esc não faz nada")
        XCTAssertEqual(act(53, .command, nil, viewer: .file), .none)
    }

    func testTypingKeysStayWithTheEditor() {
        for (code, ch) in [(0, "a"), (6, "z"), (126, nil), (125, nil), (36, nil)] as [(UInt16, String?)] {
            XCTAssertEqual(act(code, [], ch, viewer: .file, viewerFocused: true, field: true), .none, "tecla \(code) é do texto")
        }
        XCTAssertEqual(act(6, .command, "z", viewer: .file, viewerFocused: true, field: true), .none, "⌘Z é do desfazer do campo de texto")
    }
}

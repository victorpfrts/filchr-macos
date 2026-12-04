import AppKit
import XCTest
@testable import Filchr

@MainActor
final class FolderPickerTests: XCTestCase {
    /// O defeito: o seletor abria atrás da pílula e escondia o meio do diálogo (a pílula fica acima da barra de menus).
    func testThePickerSitsAboveThePillAndThePillAboveTheMenuBar() {
        XCTAssertGreaterThan(NotchPanelController.pillLevel.rawValue, NSWindow.Level.mainMenu.rawValue)
        XCTAssertGreaterThan(FolderPicker.level.rawValue, NotchPanelController.pillLevel.rawValue)
    }

    func testNoCodePathBlocksTheMainThreadWithAModalLoop() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            // Exceção deliberada: o aviso de sair do app, que já está encerrando (marcado com "runModal-ok").
            let offending = text.split(separator: "\n").filter { $0.contains(".runModal()") && !$0.contains("runModal-ok") }
            XCTAssertTrue(offending.isEmpty, "\(f.lastPathComponent): runModal trava a pílula, a música e os avisos; use FolderPicker (begin)")
        }
    }
}

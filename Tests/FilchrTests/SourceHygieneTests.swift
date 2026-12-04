import XCTest

/// Defeitos de digitação que o compilador aceita mas aparecem na tela.
final class SourceHygieneTests: XCTestCase {
    /// `"\\(valor)"` num texto do Swift imprime a barra e o parêntese ("+\(ticker.more)" apareceu assim na faixa de notícias). A interpolação é `\(`.
    func testNoStringHasADoubleBackslashBeforeAnInterpolation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        let bad = files.filter { (try? String(contentsOf: $0, encoding: .utf8))?.contains("\\\\(") == true }.map(\.lastPathComponent)
        XCTAssertTrue(bad.isEmpty, "interpolação com barra dupla em: \(bad)")
    }
}

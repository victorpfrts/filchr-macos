import XCTest
@testable import Filchr

final class StableBinaryTests: XCTestCase {
    private var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("stable-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func fakeBinary(_ name: String) -> String {
        let f = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: f.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        return f.path
    }

    func testCriaOLinkEDevolveOCaminhoEstavel() {
        let real = fakeBinary("a"), link = dir.appendingPathComponent("bin/Filchr")
        XCTAssertEqual(StableBinary.ensureLink(to: real, at: link), link.path)
        XCTAssertEqual(StableBinary.resolvedTarget(of: link), real)
    }

    func testReponteiaOLinkQuandoOBinarioMuda() {
        let a = fakeBinary("a"), b = fakeBinary("b"), link = dir.appendingPathComponent("bin/Filchr")
        StableBinary.ensureLink(to: a, at: link)
        StableBinary.ensureLink(to: b, at: link)
        XCTAssertEqual(StableBinary.resolvedTarget(of: link), b)
    }

    func testLinkQuebradoNaoContaComoDestino() {
        let a = fakeBinary("a"), link = dir.appendingPathComponent("bin/Filchr")
        StableBinary.ensureLink(to: a, at: link)
        try? FileManager.default.removeItem(atPath: a)
        XCTAssertNil(StableBinary.resolvedTarget(of: link))
    }

    func testRodarDoProprioLinkNaoCriaLacoNemApagaNada() {
        let a = fakeBinary("a"), link = dir.appendingPathComponent("bin/Filchr")
        StableBinary.ensureLink(to: a, at: link)
        XCTAssertEqual(StableBinary.ensureLink(to: link.path, at: link), link.path)
        XCTAssertEqual(StableBinary.resolvedTarget(of: link), a)
    }

    func testFalhaDeDiscoDevolveOCaminhoReal() {
        let real = fakeBinary("a")
        let impossible = URL(fileURLWithPath: real).appendingPathComponent("sub/Filchr")   // o "pai" é um arquivo
        XCTAssertEqual(StableBinary.ensureLink(to: real, at: impossible), real)
    }
}

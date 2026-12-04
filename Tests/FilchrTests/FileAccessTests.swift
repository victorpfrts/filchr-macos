import XCTest
@testable import Filchr

final class FileAccessTests: XCTestCase {
    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func put(_ s: String, _ name: String, in dir: URL) throws { try Data(s.utf8).write(to: dir.appendingPathComponent(name)) }

    // MARK: política

    func testClassifyByContent() {
        XCTAssertNil(FilePolicy.classify(Data("olá\n".utf8)))
        XCTAssertEqual(FilePolicy.classify(Data([0x41, 0, 0x42])), .binary)
        XCTAssertEqual(FilePolicy.classify(Data([0xFF, 0xFE, 0x41])), .notUTF8)
        XCTAssertEqual(FilePolicy.classify(Data(count: FileLimits.maxBytes + 1)), .tooLarge(FileLimits.maxBytes + 1))
    }

    func testConflictMarkers() {
        XCTAssertTrue(FilePolicy.hasConflictMarkers("a\n<<<<<<< HEAD\nx\n=======\ny\n>>>>>>> branch\nb\n"))
        XCTAssertFalse(FilePolicy.hasConflictMarkers("titulo\n=======\ntexto\n"), "uma linha de ===== de Markdown não é conflito")
        XCTAssertFalse(FilePolicy.hasConflictMarkers("<<<<<<< sozinho\n"))
    }

    func testResolveStaysInsideTheProjectAndFollowsLinks() throws {
        let root = try temp(), outside = try temp()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        try put("x", "a.txt", in: root); try put("secreto", "s.txt", in: outside)
        XCTAssertNotNil(FilePolicy.resolve(root: root.path, relative: "a.txt"))
        XCTAssertNil(FilePolicy.resolve(root: root.path, relative: "../\(outside.lastPathComponent)/s.txt"), "../ para fora")
        XCTAssertNil(FilePolicy.resolve(root: root.path, relative: "/etc/hosts"), "caminho absoluto não vale")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("atalho.txt"), withDestinationURL: outside.appendingPathComponent("s.txt"))
        XCTAssertNil(FilePolicy.resolve(root: root.path, relative: "atalho.txt"), "link para fora do projeto")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("interno.txt"), withDestinationURL: root.appendingPathComponent("a.txt"))
        XCTAssertNotNil(FilePolicy.resolve(root: root.path, relative: "interno.txt"), "link para dentro vale")
        XCTAssertNil(FilePolicy.resolve(root: root.path, relative: "../" + root.lastPathComponent + "-irmao/x"), "pasta irmã de nome parecido")
    }

    // MARK: leitura

    func testLoaderReadsTextAndExplainsEverythingElse() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        try put("# oi\nlinha\n", "a.md", in: dir)
        guard case .text(let c) = FileLoader.load(root: dir.path, relative: "a.md") else { return XCTFail("a.md") }
        XCTAssertEqual(c.text, "# oi\nlinha\n"); XCTAssertNil(c.readOnlyReason); XCTAssertFalse(c.crlf); XCTAssertFalse(c.bom)
        XCTAssertEqual(FileLoader.load(root: dir.path, relative: "nao-existe.txt"), .blocked(.missing))
        XCTAssertEqual(FileLoader.load(root: dir.path, relative: "../x"), .blocked(.outsideProject))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("pasta"), withIntermediateDirectories: true)
        XCTAssertEqual(FileLoader.load(root: dir.path, relative: "pasta"), .blocked(.isFolder))
        try Data([1, 0, 2]).write(to: dir.appendingPathComponent("b.bin"))
        XCTAssertEqual(FileLoader.load(root: dir.path, relative: "b.bin"), .blocked(.binary))
        try Data([0xFF, 0xFE, 0x41, 0x42]).write(to: dir.appendingPathComponent("l1.txt"))
        XCTAssertEqual(FileLoader.load(root: dir.path, relative: "l1.txt"), .blocked(.notUTF8))
        try Data(count: FileLimits.maxBytes + 10).write(to: dir.appendingPathComponent("grande.bin"))
        XCTAssertEqual(FileLoader.load(root: dir.path, relative: "grande.bin"), .blocked(.tooLarge(FileLimits.maxBytes + 10)))
    }

    func testMixedLineEndingsOpenReadOnlyBecauseSavingWouldRewriteEveryLine() throws {
        XCTAssertFalse(FilePolicy.hasMixedLineEndings(Data("a\nb\nc\n".utf8)), "só LF")
        XCTAssertFalse(FilePolicy.hasMixedLineEndings(Data("a\r\nb\r\n".utf8)), "só CRLF")
        XCTAssertFalse(FilePolicy.hasMixedLineEndings(Data("sem quebra".utf8)))
        XCTAssertTrue(FilePolicy.hasMixedLineEndings(Data("a\r\nb\nc\r\n".utf8)), "CRLF e LF")
        XCTAssertTrue(FilePolicy.hasMixedLineEndings(Data("a\rb\r".utf8)), "CR solto (Mac antigo)")
        XCTAssertTrue(FilePolicy.hasMixedLineEndings(Data("a\r\nb\rc".utf8)), "CRLF com um CR solto")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("a\r\nb\nc\r\n".utf8).write(to: dir.appendingPathComponent("misto.txt"))
        guard case .text(let m) = FileLoader.load(root: dir.path, relative: "misto.txt") else { return XCTFail("misto") }
        XCTAssertEqual(m.readOnlyReason, "Quebras de linha mistas (CRLF e LF): editar aqui as uniformizaria. Edite fora do Filchr.")
        try Data("a\r\nb\r\n".utf8).write(to: dir.appendingPathComponent("crlf.txt"))
        guard case .text(let c) = FileLoader.load(root: dir.path, relative: "crlf.txt") else { return XCTFail("crlf") }
        XCTAssertNil(c.readOnlyReason, "só CRLF continua editável (e regrava em CRLF)"); XCTAssertTrue(c.crlf)
    }

    func testLoaderNormalizesCRLFAndBOMAndFlagsReadOnly() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        try Data([0xEF, 0xBB, 0xBF] + Array("a\r\nb\r\n".utf8)).write(to: dir.appendingPathComponent("w.txt"))
        guard case .text(let c) = FileLoader.load(root: dir.path, relative: "w.txt") else { return XCTFail("w") }
        XCTAssertEqual(c.text, "a\nb\n"); XCTAssertTrue(c.crlf); XCTAssertTrue(c.bom)
        guard case .text(let p) = FileLoader.load(root: dir.path, relative: "w.txt", readOnly: true) else { return XCTFail("p") }
        XCTAssertNotNil(p.readOnlyReason)
        try put("<<<<<<< HEAD\na\n=======\nb\n>>>>>>> x\n", "c.txt", in: dir)
        guard case .text(let m) = FileLoader.load(root: dir.path, relative: "c.txt") else { return XCTFail("c") }
        XCTAssertEqual(m.readOnlyReason, "Conflito de merge: resolva fora do Filchr.")
        let ro = dir.appendingPathComponent("ro.txt"); try put("x", "ro.txt", in: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: ro.path)
        guard case .text(let r) = FileLoader.load(root: dir.path, relative: "ro.txt") else { return XCTFail("ro") }
        XCTAssertEqual(r.readOnlyReason, "Sem permissão para gravar neste arquivo.")
    }

    // MARK: gravação

    func testWriterSavesAndRefusesWhenTheDiskChanged() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        try put("um\n", "a.txt", in: dir)
        guard case .text(let c) = FileLoader.load(root: dir.path, relative: "a.txt") else { return XCTFail("load") }
        let w = DiskFileWriter()
        // outro programa mexe no arquivo depois da leitura
        try put("do claude\n", "a.txt", in: dir)
        XCTAssertEqual(w.write(text: "meu\n", root: dir.path, relative: "a.txt", expecting: c.mark, crlf: false, bom: false, overwrite: false), .conflict(diskMissing: false))
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.txt")), "do claude\n", "nada foi gravado")
        // por cima, com confirmação
        guard case .saved(let mark) = w.write(text: "meu\n", root: dir.path, relative: "a.txt", expecting: c.mark, crlf: false, bom: false, overwrite: true) else { return XCTFail("overwrite") }
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.txt")), "meu\n")
        // com a marca nova, grava normalmente
        guard case .saved = w.write(text: "meu 2\n", root: dir.path, relative: "a.txt", expecting: mark, crlf: false, bom: false, overwrite: false) else { return XCTFail("normal") }
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.txt")), "meu 2\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["a.txt"], "sem sobras do arquivo temporário")
    }

    func testWriterKeepsCRLFBOMAndPermissions() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("run.sh")
        try Data([0xEF, 0xBB, 0xBF] + Array("a\r\nb\r\n".utf8)).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        guard case .text(let c) = FileLoader.load(root: dir.path, relative: "run.sh") else { return XCTFail("load") }
        guard case .saved = DiskFileWriter().write(text: "a\nb\nc\n", root: dir.path, relative: "run.sh", expecting: c.mark, crlf: c.crlf, bom: c.bom, overwrite: false) else { return XCTFail("save") }
        XCTAssertEqual(try Data(contentsOf: url), Data([0xEF, 0xBB, 0xBF] + Array("a\r\nb\r\nc\r\n".utf8)))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: url.path))[.posixPermissions] as? Int, 0o755, "continua executável")
    }

    /// Tags do Finder, "baixado da internet" e afins vivem em atributos estendidos: salvar não pode apagá-los.
    func testWriterKeepsExtendedAttributesLikeFinderTags() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tag.md"); try put("um\n", "tag.md", in: dir)
        let name = "com.apple.metadata:_kMDItemUserTags", value = Data("Importante".utf8)
        XCTAssertEqual(value.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, value.count, 0, 0) }, 0, "não deu para pôr o atributo de teste")
        guard case .text(let c) = FileLoader.load(root: dir.path, relative: "tag.md") else { return XCTFail("load") }
        guard case .saved = DiskFileWriter().write(text: "dois\n", root: dir.path, relative: "tag.md", expecting: c.mark, crlf: false, bom: false, overwrite: false) else { return XCTFail("save") }
        var buffer = [UInt8](repeating: 0, count: 64)
        let n = getxattr(url.path, name, &buffer, buffer.count, 0, 0)
        XCTAssertEqual(n, value.count, "o atributo sumiu depois de salvar")
        XCTAssertEqual(Data(buffer.prefix(max(n, 0))), value)
        XCTAssertEqual(try String(contentsOf: url), "dois\n")
    }

    func testWriterRefusesOutsideTheProjectAndMissingFiles() throws {
        let root = try temp(), outside = try temp()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        try put("x", "s.txt", in: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("atalho"), withDestinationURL: outside.appendingPathComponent("s.txt"))
        let mark = FileMark(modified: .now, size: 1, digest: "x")
        if case .failed = DiskFileWriter().write(text: "pwned", root: root.path, relative: "atalho", expecting: mark, crlf: false, bom: false, overwrite: true) {} else { XCTFail("deveria recusar") }
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("s.txt")), "x", "o arquivo de fora não foi tocado")
        XCTAssertEqual(DiskFileWriter().write(text: "a", root: root.path, relative: "sumiu.txt", expecting: mark, crlf: false, bom: false, overwrite: false), .conflict(diskMissing: true))
        XCTAssertEqual(DiskFileWriter().write(text: String(repeating: "x", count: FileLimits.maxBytes + 1), root: root.path, relative: "g.txt", expecting: mark, crlf: false, bom: false, overwrite: true), .failed("o arquivo passaria de 1 MB"))
    }

    func testMarkQuickChangesWithTheFile() throws {
        let dir = try temp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.txt"); try put("um", "a.txt", in: dir)
        let a = try XCTUnwrap(FileMark.read(at: url)), q = try XCTUnwrap(FileMark.quick(at: url))
        XCTAssertEqual(a.size, 2); XCTAssertEqual(q.size, 2)
        try put("dois!", "a.txt", in: dir)
        XCTAssertNotEqual(FileMark.read(at: url)?.digest, a.digest)
        XCTAssertNil(FileMark.read(at: dir.appendingPathComponent("nada")))
    }

    func testMessages() {
        XCTAssertEqual(FilePresentation.message(for: .tooLarge(18_000_000), name: "c.jsonl").detail, "c.jsonl tem 18,0 MB. O limite de leitura é 1 MB.")
        XCTAssertFalse(FilePresentation.message(for: .outsideProject, name: "x").canReveal)
        XCTAssertTrue(FilePresentation.message(for: .binary, name: "x").canReveal)
        XCTAssertEqual(FilePresentation.sizeText(310_000), "310 KB")
    }
}
